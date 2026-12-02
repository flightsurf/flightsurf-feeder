#!/bin/bash
# Fedora RPM tests with a throwaway key (never the real one):
#   [FS_FEDORA_RELEASE=44] bash tests/packages/rpm.sh [x86_64|aarch64]
# (default: this machine's, first of FEDORA_RELEASES). Uses the RPMs in
# dist/rpm/<release>/ (packaging/rpm/build.sh), builds the signed
# repository variants (tests/packages/rpm-prepare.sh), and runs
# tests/packages/rpm.bats in a Fedora systemd container without network.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck source=tests/docker-cleanup.sh
source tests/docker-cleanup.sh
# shellcheck source=packaging/pins.env
source packaging/pins.env
# shellcheck source=packaging/suites.sh
source packaging/suites.sh
fs_fedora
RELEASE=$FS_FEDORA_RELEASE

ARCH=${1:-$(case $(uname -m) in (arm64 | aarch64) echo aarch64 ;; (*) echo x86_64 ;; esac)}
case $ARCH in
    x86_64) PLATFORM=linux/amd64 ;;
    aarch64) PLATFORM=linux/arm64 ;;
    *) echo "unknown architecture: $ARCH" >&2; exit 2 ;;
esac

WORK=$(mktemp -d)
cid=""
BUILD=""
trap 'fs_docker_cleanup; fs_remove_work "$WORK" "$BUILD" "$PLATFORM"' EXIT
mkdir -p "$WORK/in"
cp dist/rpm/"$RELEASE/$ARCH"/flightsurf-readsb-*.fc"$RELEASE"."$ARCH".rpm \
    dist/rpm/"$RELEASE/$ARCH"/flightsurf-mlat-client-*.fc"$RELEASE"."$ARCH".rpm "$WORK/in/"
# shellcheck disable=SC2012 # the newest flightsurf-feeder build of this release
cp "$(ls -t dist/rpm/"$RELEASE"/*/flightsurf-feeder-*.fc"$RELEASE".noarch.rpm | head -n 1)" "$WORK/in/"

BUILD=flightsurf-rpm-build:$RELEASE-$ARCH
docker buildx build -q --platform "$PLATFORM" --load --build-arg FEDORA_RELEASE="$RELEASE" \
    -t "$BUILD" -f packaging/rpm/Dockerfile packaging/rpm >/dev/null
docker run "${FS_DOCKER_LABEL[@]}" --rm --platform "$PLATFORM" -v "$PWD:/src:ro" -v "$WORK:/work" "$BUILD" \
    bash -c 'bash /src/tests/packages/rpm-prepare.sh /work /work/in/*.rpm'

IMAGE=flightsurf-fedora-test:$RELEASE-$ARCH
docker buildx build -q --platform "$PLATFORM" --load --build-arg FEDORA_RELEASE="$RELEASE" \
    -t "$IMAGE" -f tests/packages/Dockerfile.fedora tests/packages >/dev/null
cid=$(docker run "${FS_DOCKER_LABEL[@]}" -d --platform "$PLATFORM" --network none --privileged --cgroupns=host \
    -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock \
    -v "$PWD:/src:ro" -v "$WORK:/work" "$IMAGE")
for _ in $(seq 60); do
    state=$(docker exec "$cid" systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
done
echo "== Fedora $RELEASE $ARCH: RPMs and signed DNF repository (throwaway key, no network)"
docker exec "$cid" bats /src/tests/packages/rpm.bats

# The installer (install.sh) on a system that never had the packages.
cid=$(docker run "${FS_DOCKER_LABEL[@]}" -d --platform "$PLATFORM" --network none --privileged --cgroupns=host \
    -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock \
    -v "$PWD:/src:ro" -v "$WORK:/work" "$IMAGE")
for _ in $(seq 60); do
    state=$(docker exec "$cid" systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
done
echo "== Fedora $RELEASE $ARCH: installer (install.sh, throwaway key, no network)"
docker exec "$cid" bats /src/tests/packages/install-rpm.bats
# No container of this run may be left behind.
fs_docker_check_clean
