#!/bin/bash
# Builds the Debian packages locally with Docker (buildx + QEMU for the
# foreign architectures):
#   [FS_SUITE=bookworm] bash packaging/build.sh [amd64] [arm64] [armhf]
# (default: all three, for the first suite of DEBIAN_SUITES in pins.env).
# armhf is built on Raspberry Pi OS (32-bit, ARMv6+VFP; packaging/raspios/),
# so one build serves Pi Zero / Pi 1, newer Pis and Debian armhf. Packages and source archives go to dist/<suite>/<target>/. flightsurf-feeder
# (architecture all, also per suite) is built with the first architecture (FS_BUILD_FEEDER=0:
# not at all).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=tests/docker-cleanup.sh
source tests/docker-cleanup.sh
# shellcheck source=packaging/arch.sh
source packaging/arch.sh
trap fs_docker_cleanup EXIT

ARCHES=("$@")
((${#ARCHES[@]})) || ARCHES=(amd64 arm64 armhf)

feeder=${FS_BUILD_FEEDER:-1}
for arch in "${ARCHES[@]}"; do
    fs_arch "$arch"
    [[ $FS_DIST == "$FS_SUITE/$arch" ]] || { echo "$arch is a test target only" >&2; exit 2; }
    fs_ensure_base
    plat=$FS_PLATFORM
    image=flightsurf-deb-build:$FS_TAG
    docker buildx build -q --platform "$plat" --load --build-arg BASE="$FS_BASE" \
        -t "$image" -f packaging/Dockerfile.build packaging >/dev/null
    rm -rf "dist/$FS_DIST"
    mkdir -p "dist/$FS_DIST"
    docker run "${FS_DOCKER_LABEL[@]}" --rm --platform "$plat" -e BUILD_FEEDER="$feeder" -e SUITE="$FS_SUITE" \
        ${FS_QEMU_ENV[@]+"${FS_QEMU_ENV[@]}"} -v "$PWD:/src:ro" -v "$PWD/dist/$FS_DIST:/out" "$image" \
        bash /src/packaging/build-in-container.sh
    for pkg in flightsurf-readsb flightsurf-mlat-client; do
        ls "dist/$FS_DIST/${pkg}_"*"$(fs_deb_suffix "$FS_SUITE")_$FS_DEBARCH.deb" >/dev/null \
            || { echo "no $pkg package for $FS_SUITE $arch" >&2; exit 1; }
    done
    feeder=0
done
# No container of this run may be left behind.
fs_docker_check_clean
