#!/bin/bash
# Builds the Fedora RPMs locally with Docker (buildx + QEMU):
#   [FS_FEDORA_RELEASE=44] bash packaging/rpm/build.sh [x86_64] [aarch64]
# (default: both, for the first of FEDORA_RELEASES in pins.env). Results go to
# dist/rpm/<release>/<arch>/; flightsurf-feeder (noarch, also per release) is
# built with the first architecture (FS_BUILD_FEEDER=0: not at all).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck source=tests/docker-cleanup.sh
source tests/docker-cleanup.sh
trap fs_docker_cleanup EXIT
# shellcheck source=packaging/pins.env
source packaging/pins.env
# shellcheck source=packaging/suites.sh
source packaging/suites.sh
fs_fedora

ARCHES=("$@")
((${#ARCHES[@]})) || ARCHES=(x86_64 aarch64)
feeder=${FS_BUILD_FEEDER:-1}
for arch in "${ARCHES[@]}"; do
    case $arch in
        x86_64) plat=linux/amd64 ;;
        aarch64) plat=linux/arm64 ;;
        *) echo "unknown architecture: $arch" >&2; exit 2 ;;
    esac
    image=flightsurf-rpm-build:$FS_FEDORA_RELEASE-$arch
    out=dist/rpm/$FS_FEDORA_RELEASE/$arch
    docker buildx build -q --platform "$plat" --load --build-arg FEDORA_RELEASE="$FS_FEDORA_RELEASE" \
        -t "$image" -f packaging/rpm/Dockerfile packaging/rpm >/dev/null
    rm -rf "$out"
    mkdir -p "$out"
    docker run "${FS_DOCKER_LABEL[@]}" --rm --platform "$plat" -e BUILD_FEEDER="$feeder" \
        -v "$PWD:/src:ro" -v "$PWD/$out:/out" "$image" \
        bash /src/packaging/rpm/build-in-container.sh
    feeder=0
done
# No container of this run may be left behind.
fs_docker_check_clean
