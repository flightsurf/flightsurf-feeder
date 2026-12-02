#!/bin/bash
# Package lifecycle tests (tests/packages/lifecycle.bats) for one architecture
# in a systemd container, with the packages from dist/<suite>/ (packaging/build.sh):
#   [FS_SUITE=bookworm] bash tests/packages/run.sh [amd64|arm64|armhf|armhf-debian]
# (default: this machine's, first suite of DEBIAN_SUITES). armhf runs on
# Raspberry Pi OS (emulated ARM1176), armhf-debian runs the same packages on
# Debian armhf.
# Foreign architectures run under QEMU. The dependencies are installed with
# network access first; the tests themselves run without network.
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

DEBS=$(mktemp -d)
trap 'fs_docker_cleanup; rm -rf "$DEBS"' EXIT
cp dist/"$FS_DIST"/flightsurf-readsb_*_"$DEBARCH".deb dist/"$FS_DIST"/flightsurf-mlat-client_*_"$DEBARCH".deb "$DEBS"/
# shellcheck disable=SC2012 # the newest flightsurf-feeder build of this suite
cp "$(ls -t dist/"$FS_SUITE"/*/flightsurf-feeder_*_all.deb | head -n 1)" "$DEBS"/

IMAGE=flightsurf-feeder-test:$FS_TAG
docker buildx build -q --platform "$PLATFORM" --load --build-arg BASE="$FS_BASE" -t "$IMAGE" tests >/dev/null
cid=$(docker run "${FS_DOCKER_LABEL[@]}" ${FS_QEMU_ENV[@]+"${FS_QEMU_ENV[@]}"} -d --platform "$PLATFORM" --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
    --tmpfs /run --tmpfs /run/lock -v "$PWD:/src:ro" -v "$DEBS:/debs:ro" "$IMAGE")
for _ in $(seq 60); do
    state=$(docker exec "$cid" systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
done
if [[ -n $FS_QEMU_CPU ]]; then
    # Services do not inherit the container environment: emulate the same CPU
    # for them, so ARMv7 code fails there too.
    docker exec "$cid" bash -c "mkdir -p /etc/systemd/system.conf.d \
        && printf '[Manager]\nDefaultEnvironment=QEMU_CPU=$FS_QEMU_CPU\n' >/etc/systemd/system.conf.d/qemu-cpu.conf \
        && systemctl daemon-reexec"
    sleep 2
fi
echo "== $FS_SUITE $ARCH: $(docker exec "$cid" dpkg --print-architecture) on $(docker exec "$cid" uname -m), dependencies"
# Install once to pull the dependencies from Debian, then purge the packages
# again: the tests start from a system that never had them.
docker exec "$cid" bash -c 'apt-get update -qq && apt-get install -y -qq /debs/*.deb >/dev/null \
    && apt-get purge -y -qq flightsurf-feeder flightsurf-readsb flightsurf-mlat-client >/dev/null \
    && rm -rf /var/backups/flightsurf-uuid.*'
# Docker images ship a policy-rc.d that stops maintainer scripts from starting
# or stopping services; a real system has none.
docker exec "$cid" rm -f /usr/sbin/policy-rc.d
docker network disconnect bridge "$cid"
echo "== $FS_SUITE $ARCH: package lifecycle (no network)"
docker exec -e DEBS=/debs "$cid" bats /src/tests/packages/lifecycle.bats
# No container of this run may be left behind.
fs_docker_check_clean
