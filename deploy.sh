#!/bin/sh
set -e

# Usage: sh deploy.sh [--image="?"] [--platform="linux/amd64"] [--no-latest] [--no-push]
#
# Builds the Maxwell image from the local Dockerfile and pushes it to the same
# registry the storage-api uses: Docker Hub under the "translatednet" org
# (login as devtranslated). Tags are derived from the pom.xml version.
REGISTRY_NAMESPACE="translatednet"
NAME="maxwell"
VERSION=$(grep -m1 -oE '<version>[^<]+</version>' pom.xml | sed -e 's/<version>//' -e 's#</version>##')
PLATFORM="linux/amd64,linux/arm64"
PUSH=1
LATEST=1
# Source tree of the translated mysql-binlog-connector-java fork, built and installed inside the
# image (see Dockerfile). Override with BINLOG_CONNECTOR_CONTEXT if it lives elsewhere.
BINLOG_CONNECTOR_CONTEXT="${BINLOG_CONNECTOR_CONTEXT:-../mysql-binlog-connector-java}"

while [ $# -gt 0 ]; do
  case "$1" in
    --image=*)    IMAGE="${1#*=}" ;;
    --platform=*) PLATFORM="${1#*=}" ;;
    --no-latest*) LATEST=0 ;;
    --no-push*)   PUSH=0 ;;
    *) echo "Unsupported argument: ${1}" >&2; exit 1 ;;
  esac
  shift
done

if [ -z "${VERSION}" ]; then
  echo "Could not determine version from pom.xml" >&2
  exit 1
fi

IMAGE="${IMAGE:-${REGISTRY_NAMESPACE}/${NAME}:${VERSION}}"
IMAGE_LATEST="${REGISTRY_NAMESPACE}/${NAME}:latest"

cat <<EOF
==> Deploy parameters
    name:     ${NAME}
    version:  ${VERSION}
    image:    ${IMAGE}
    latest:   $([ "${LATEST}" -eq 1 ] && echo "${IMAGE_LATEST}" || echo "<skipped>")
    platform: ${PLATFORM}
    push:     ${PUSH}
    binlog connector ctx: ${BINLOG_CONNECTOR_CONTEXT}
EOF

if [ ! -f "${BINLOG_CONNECTOR_CONTEXT}/pom.xml" ]; then
  echo "binlog connector source not found at ${BINLOG_CONNECTOR_CONTEXT} (set BINLOG_CONNECTOR_CONTEXT)" >&2
  exit 1
fi

TAGS="-t ${IMAGE}"
if [ "${LATEST}" -eq 1 ]; then
  TAGS="${TAGS} -t ${IMAGE_LATEST}"
fi

if [ "${PUSH}" -eq 1 ]; then
  OUTPUT="--push"
else
  # `docker buildx --load` can only import a single-platform image into the
  # local store. A multi-platform (manifest list) build has nowhere to load to,
  # so refuse rather than fail deep inside buildx.
  case "${PLATFORM}" in
    *,*) echo "--no-push requires a single --platform (got: ${PLATFORM})" >&2; exit 1 ;;
  esac
  OUTPUT="--load"
fi

echo "==> Building ${IMAGE} via buildx"
# shellcheck disable=SC2086
docker buildx build \
  --platform "${PLATFORM}" \
  --build-context binlog_connector="${BINLOG_CONNECTOR_CONTEXT}" \
  ${TAGS} \
  ${OUTPUT} \
  .

echo "==> Done"
