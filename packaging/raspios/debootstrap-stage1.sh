#!/bin/bash
# First debootstrap stage of the Raspberry Pi OS base (runs in the Debian image
# of the same suite, on any architecture): verified keys, then the root file system as
# /out/rootfs.tar plus the keyrings and the APT sources.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
# gpgv: debootstrap prefers it to sqv, which (trixie) rejects the Raspbian
# key: its binding signature uses SHA1.
apt-get install -y -qq --no-install-recommends debootstrap gnupg gpgv curl ca-certificates >/dev/null

# key URL FINGERPRINT OUT: download a key and refuse any other fingerprint.
key() {
    local fpr
    curl -fsSL "$1" -o /tmp/key.asc
    fpr=$(gpg --batch --show-keys --with-colons /tmp/key.asc | awk -F: '/^fpr/ { print $10; exit }')
    if [[ $fpr != "$2" ]]; then
        echo "ERROR: $1 has fingerprint $fpr, expected $2" >&2
        exit 1
    fi
    gpg --batch --yes --dearmor -o "$3" /tmp/key.asc
}
key "$RASPBIAN_KEY_URL" "$RASPBIAN_KEY_FINGERPRINT" /out/raspbian-archive-keyring.gpg
key "$RASPBERRYPI_KEY_URL" "$RASPBERRYPI_KEY_FINGERPRINT" /out/raspberrypi-archive-keyring.gpg

debootstrap --foreign --arch=armhf --variant=minbase --include=gpgv --keyring=/out/raspbian-archive-keyring.gpg \
    "$RASPIOS_SUITE" /rootfs "$RASPBIAN_MIRROR"
# Docker mounts its own /proc, /sys and /dev: give it plain directories.
rm -rf /rootfs/proc /rootfs/sys /rootfs/dev
mkdir -m 0755 /rootfs/proc /rootfs/sys /rootfs/dev
tar -C /rootfs -cf /out/rootfs.tar .
cat >/out/raspios.sources <<SOURCES
Types: deb
URIs: $RASPBIAN_MIRROR
Suites: $RASPIOS_SUITE
Components: main contrib non-free rpi
Signed-By: /usr/share/keyrings/raspbian-archive-keyring.gpg

Types: deb
URIs: $RASPBERRYPI_MIRROR
Suites: $RASPIOS_SUITE
Components: main
Signed-By: /usr/share/keyrings/raspberrypi-archive-keyring.gpg
SOURCES
