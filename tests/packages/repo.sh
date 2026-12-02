#!/bin/bash
# Signed APT repository tests with a throwaway key (never the real one):
#   [FS_SUITE=bookworm] bash tests/packages/repo.sh [amd64|arm64|armhf|armhf-debian]
# (default: this machine's, first suite of DEBIAN_SUITES). Builds the
# repository variants (tests/packages/repo-prepare.sh) from the packages in
# dist/<suite>/, serves them over HTTP in a container without network and
# runs tests/packages/repo.bats there, then the installer (install.sh,
# tests/packages/install.bats) in a fresh container.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck source=tests/docker-cleanup.sh
source tests/docker-cleanup.sh
# shellcheck source=packaging/arch.sh
source packaging/arch.sh

ARCH=${1:-$(case $(uname -m) in (arm64 | aarch64) echo arm64 ;; (armv6l | armv7l) echo armhf ;; (*) echo amd64 ;; esac)}
fs_arch "$ARCH"
fs_ensure_base
PLATFORM=$FS_PLATFORM
DEBARCH=$FS_DEBARCH

WORK=$(mktemp -d)
cid=""
BUILD=""
trap 'fs_docker_cleanup; fs_remove_work "$WORK" "$BUILD" "$PLATFORM"' EXIT
mkdir -p "$WORK/in"
cp dist/"$FS_DIST"/flightsurf-readsb_*_"$DEBARCH".deb dist/"$FS_DIST"/flightsurf-mlat-client_*_"$DEBARCH".deb "$WORK/in/"
# shellcheck disable=SC2012 # the newest flightsurf-feeder build of this suite
cp "$(ls -t dist/"$FS_SUITE"/*/flightsurf-feeder_*_all.deb | head -n 1)" "$WORK/in/"

BUILD=flightsurf-deb-build:$FS_TAG
docker buildx build -q --platform "$PLATFORM" --load --build-arg BASE="$FS_BASE" -t "$BUILD" -f packaging/Dockerfile.build packaging >/dev/null
docker run "${FS_DOCKER_LABEL[@]}" ${FS_QEMU_ENV[@]+"${FS_QEMU_ENV[@]}"} --rm --platform "$PLATFORM" -e SUITE="$FS_SUITE" \
    -v "$PWD:/src:ro" -v "$WORK:/work" "$BUILD" \
    bash -c 'bash /src/tests/packages/repo-prepare.sh /work /work/in/*.deb'

IMAGE=flightsurf-feeder-test:$FS_TAG
docker buildx build -q --platform "$PLATFORM" --load --build-arg BASE="$FS_BASE" -t "$IMAGE" tests >/dev/null
cid=$(docker run "${FS_DOCKER_LABEL[@]}" ${FS_QEMU_ENV[@]+"${FS_QEMU_ENV[@]}"} -d --platform "$PLATFORM" -v "$PWD:/src:ro" -v "$WORK:/work" "$IMAGE" sleep infinity)
# Dependencies from Debian first (with network): install the packages once and
# purge them again; then only the test repository. gpgv: the README's
# fingerprint check (apt itself verifies with sqv on trixie).
docker exec "$cid" bash -c 'apt-get update -qq && apt-get install -y -qq python3 gpgv /work/in/*.deb >/dev/null \
    && apt-get purge -y -qq flightsurf-feeder flightsurf-readsb flightsurf-mlat-client >/dev/null \
    && rm -rf /var/backups/flightsurf-uuid.* \
    && rm -f /etc/apt/sources.list.d/* /etc/apt/sources.list && rm -rf /var/lib/apt/lists/*'
docker network disconnect bridge "$cid"
echo "== $FS_SUITE $ARCH: signed repository (throwaway key, no network)"
docker exec -e SUITE="$FS_SUITE" "$cid" bats /src/tests/packages/repo.bats

# The installer starts from a system that never had the packages; curl, gnupg
# and git as on a typical receiver.
cid=$(docker run "${FS_DOCKER_LABEL[@]}" ${FS_QEMU_ENV[@]+"${FS_QEMU_ENV[@]}"} -d --platform "$PLATFORM" -v "$PWD:/src:ro" -v "$WORK:/work" "$IMAGE" sleep infinity)
docker exec "$cid" bash -c 'apt-get update -qq && apt-get install -y -qq python3 curl gnupg git /work/in/*.deb >/dev/null \
    && apt-get purge -y -qq flightsurf-feeder flightsurf-readsb flightsurf-mlat-client >/dev/null \
    && rm -rf /var/backups/flightsurf-uuid.* /etc/flightsurf /var/lib/flightsurf \
    && rm -f /etc/apt/sources.list.d/* /etc/apt/sources.list && rm -rf /var/lib/apt/lists/*'
docker network disconnect bridge "$cid"
echo "== $FS_SUITE $ARCH: installer (install.sh, throwaway key, no network)"
docker exec -e SUITE="$FS_SUITE" "$cid" bats /src/tests/packages/install.bats
# No container of this run may be left behind.
fs_docker_check_clean
