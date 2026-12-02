#!/bin/bash
# Builds the Docker image flightsurf-raspios:<suite>: a minimal Raspberry Pi
# OS (32-bit, armhf ARMv6+VFP) root file system, from Raspberry Pi OS's own
# archives (Raspbian + archive.raspberrypi.com), checked against the pinned
# key fingerprints in packaging/pins.env. QEMU runs the second stage.
#   bash packaging/raspios/make-base.sh [SUITE]   (default: first of RASPIOS_SUITES)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck source=tests/docker-cleanup.sh
source tests/docker-cleanup.sh
# shellcheck source=packaging/pins.env
source packaging/pins.env
RASPIOS_SUITE=${1:-${RASPIOS_SUITES%% *}}
[[ " $RASPIOS_SUITES " == *" $RASPIOS_SUITE "* ]] || { echo "unknown suite: $RASPIOS_SUITE (RASPIOS_SUITES: $RASPIOS_SUITES)" >&2; exit 2; }
WORK=$(mktemp -d)
trap 'fs_docker_cleanup; rm -rf "$WORK"' EXIT

docker run "${FS_DOCKER_LABEL[@]}" --rm -v "$PWD:/src:ro" -v "$WORK:/out" \
    -e "RASPIOS_SUITE=$RASPIOS_SUITE" -e "RASPBIAN_MIRROR=$RASPBIAN_MIRROR" \
    -e "RASPBIAN_KEY_URL=$RASPBIAN_KEY_URL" -e "RASPBIAN_KEY_FINGERPRINT=$RASPBIAN_KEY_FINGERPRINT" \
    -e "RASPBERRYPI_MIRROR=$RASPBERRYPI_MIRROR" -e "RASPBERRYPI_KEY_URL=$RASPBERRYPI_KEY_URL" \
    -e "RASPBERRYPI_KEY_FINGERPRINT=$RASPBERRYPI_KEY_FINGERPRINT" \
    "debian:$RASPIOS_SUITE" bash /src/packaging/raspios/debootstrap-stage1.sh

docker buildx build --progress=plain --platform linux/arm/v6 --load -t "flightsurf-raspios:$RASPIOS_SUITE" \
    -f packaging/raspios/Dockerfile.base "$WORK" >/dev/null
echo "flightsurf-raspios:$RASPIOS_SUITE: $(docker run "${FS_DOCKER_LABEL[@]}" --rm --platform linux/arm/v6 \
    "flightsurf-raspios:$RASPIOS_SUITE" sh -c '. /etc/os-release; echo "$PRETTY_NAME, $(dpkg --print-architecture), $(uname -m)"')"
fs_docker_check_clean
