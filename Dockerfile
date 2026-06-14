FROM maven:3.9.9-eclipse-temurin-23 AS builder
ENV MAXWELL_VERSION=1.44.1 KAFKA_VERSION=1.0.0


RUN apt-get update \
    && apt-get -y upgrade \
    && apt-get install -y make

# Build and install the translated fork of mysql-binlog-connector-java, which adds streaming
# TRANSACTION_PAYLOAD unwrap for binlog_transaction_compression (Maxwell depends on it as
# com.zendesk:mysql-binlog-connector-java:0.30.4-SNAPSHOT). The fork source is supplied as a buildx
# named build context, e.g. --build-context binlog_connector=../mysql-binlog-connector-java
# (deploy.sh wires this up). Only the pom + sources are copied; tests/javadoc/signing are skipped.
COPY --from=binlog_connector pom.xml /tmp/binlog-connector/pom.xml
COPY --from=binlog_connector src /tmp/binlog-connector/src
RUN cd /tmp/binlog-connector \
    && mvn -B -DskipTests -Dgpg.skip=true -Dmaven.javadoc.skip=true install

# prime so we can have a cached image of the maven deps
COPY pom.xml /tmp
RUN cd /tmp && mvn dependency:resolve

COPY . /workspace
RUN cd /workspace \
    && KAFKA_VERSION=$KAFKA_VERSION make package MAXWELL_VERSION=$MAXWELL_VERSION \
    && mkdir /app \
    && mv /workspace/target/maxwell-$MAXWELL_VERSION/maxwell-$MAXWELL_VERSION/* /app/ \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* /usr/share/doc/* /workspace/ /root/.m2/ \
    && echo "$MAXWELL_VERSION" > /REVISION

# Build clean image with non-root priveledge.
# (openjdk:* images are deprecated/removed from Docker Hub; use the maintained Temurin JDK 23 image,
# matching the builder's eclipse-temurin-23 lineage.)
FROM eclipse-temurin:23-jdk

RUN apt-get update \
    && apt-get -y upgrade

# Add curl, required to add an healthcheck as a docker command
RUN apt-get -y install --no-install-recommends curl jq

COPY --from=builder /app /app
COPY --from=builder /REVISION /REVISION

WORKDIR /app

# The Temurin 23 base (Ubuntu noble) ships a default uid/gid 1000 "ubuntu" user; drop it so we can
# claim uid 1000 for maxwell (the old openjdk Debian-slim base had no such user).
RUN (userdel -r ubuntu 2>/dev/null || true) \
    && (groupdel ubuntu 2>/dev/null || true) \
    && useradd -u 1000 maxwell -d /app
RUN chown 1000:1000 /app

USER 1000

CMD [ "/bin/bash", "-c", "bin/maxwell-docker" ]
