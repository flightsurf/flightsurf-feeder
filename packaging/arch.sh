#!/bin/bash
# shellcheck disable=SC2034 # FS_* are used by the scripts that source this
# Build and test targets of the Debian packages (sourced from the repository
# root; also loads packaging/pins.env and packaging/suites.sh):
#   fs_arch TARGET   for the suite FS_SUITE (environment, default the first of
#                    DEBIAN_SUITES) sets FS_SUITE, FS_PLATFORM (Docker),
#                    FS_DEBARCH (dpkg), FS_DIST (dist/<suite>/<arch>, the
#                    packages), FS_BASE (base image), FS_TAG (image tag) and
#                    FS_QEMU_ENV (docker run options).
#     amd64, arm64   Debian.
#     armhf          one build for all 32-bit ARM: made on Raspberry Pi OS
#                    (ARMv6+VFP), so it runs on Pi Zero / Pi 1, Pi 2 and newer,
#                    and Debian armhf. Tested on Raspberry Pi OS with QEMU
#                    emulating an ARM1176 (Pi Zero / Pi 1): ARMv7 code fails.
#     armhf-debian   test only: the armhf packages on Debian armhf.
#   fs_ensure_base   builds the Raspberry Pi OS base image when it is missing.
# shellcheck source=packaging/pins.env
source packaging/pins.env
# shellcheck source=packaging/suites.sh
source packaging/suites.sh

fs_arch() {
    fs_suite || return
    FS_BASE=debian:$FS_SUITE
    FS_QEMU_CPU=""
    FS_QEMU_ENV=()
    FS_DIST=$FS_SUITE/$1
    FS_TAG=$FS_SUITE-$1
    case $1 in
        amd64) FS_PLATFORM=linux/amd64 FS_DEBARCH=amd64 ;;
        arm64) FS_PLATFORM=linux/arm64 FS_DEBARCH=arm64 ;;
        armhf)
            fs_in "$FS_SUITE" "$RASPIOS_SUITES" || {
                echo "no Raspberry Pi OS $FS_SUITE (RASPIOS_SUITES: $RASPIOS_SUITES)" >&2
                return 2
            }
            FS_PLATFORM=linux/arm/v6 FS_DEBARCH=armhf FS_BASE=flightsurf-raspios:$FS_SUITE
            FS_QEMU_CPU=arm1176
            FS_QEMU_ENV=(-e QEMU_CPU=arm1176)
            ;;
        armhf-debian) FS_PLATFORM=linux/arm/v7 FS_DEBARCH=armhf FS_DIST=$FS_SUITE/armhf ;;
        *)
            echo "unknown target: $1 (amd64, arm64, armhf; for tests also armhf-debian)" >&2
            return 2
            ;;
    esac
}

fs_ensure_base() {
    [[ $FS_BASE == flightsurf-raspios:* ]] || return 0
    docker image inspect "$FS_BASE" &>/dev/null || bash packaging/raspios/make-base.sh "$FS_SUITE"
}
