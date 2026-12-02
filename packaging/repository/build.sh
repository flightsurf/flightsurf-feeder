#!/bin/bash
# Builds flightsurf-repository: the APT source and the public key of the
# FlightSurf repository. Runs in the build image (packaging/Dockerfile.build):
#   build.sh PUBLIC_KEY OUT_DIR [SUITE...]   (default: every suite of DEBIAN_SUITES)
# One package per suite, version REPOSITORY_VERSION~debNN, whose sources file
# names that suite. PUBLIC_KEY is the repository's public signing key (armored or binary); it
# must hold public keys only. REPOSITORY_URL overrides the address in pins.env
# (the tests use a local one).
set -euo pipefail

KEY=$1
OUT=$2
shift 2
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
# shellcheck source=packaging/suites.sh
source "$SRC/packaging/suites.sh"
SUITES=("$@")
# shellcheck disable=SC2206 # one suite per word
((${#SUITES[@]})) || SUITES=($DEBIAN_SUITES)
URL=${FS_REPOSITORY_URL:-$REPOSITORY_URL}
export SOURCE_DATE_EPOCH=$REPOSITORY_SOURCE_DATE_EPOCH
export TZ=UTC LC_ALL=C
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

export GNUPGHOME="$WORK/gnupg"
mkdir -m 0700 "$GNUPGHOME"
if gpg --batch --show-keys --with-colons "$KEY" | grep -q '^sec'; then
    echo "ERROR: $KEY holds a secret key; give the public key only." >&2
    exit 1
fi
echo "Repository key:"
gpg --batch --show-keys --with-fingerprint "$KEY"

gpg --batch --yes --dearmor -o "$WORK/keyring.gpg" "$KEY" 2>/dev/null || cp "$KEY" "$WORK/keyring.gpg"
mkdir -p "$OUT"
for suite in "${SUITES[@]}"; do
    version=$REPOSITORY_VERSION$(fs_deb_suffix "$suite")
    dir="$WORK/$suite/flightsurf-repository"
    mkdir -p "$WORK/$suite"
    cp -r "$SRC/packaging/repository" "$dir"
    cp "$WORK/keyring.gpg" "$dir/flightsurf-archive-keyring.gpg"
    sed -e "s|@URL@|$URL|" -e "s|@SUITE@|$suite|" "$dir/flightsurf.sources.in" >"$dir/flightsurf.sources"
    sed -i "s|@MAINTAINER@|$MAINTAINER|" "$dir/debian/control"
    cat >"$dir/debian/changelog" <<CHANGES
flightsurf-repository ($version) $suite; urgency=medium

  * Repository $URL, suite $suite.

 -- $MAINTAINER  $(date -R -d "@$SOURCE_DATE_EPOCH")
CHANGES
    (cd "$dir" && dpkg-buildpackage -b -us -uc >/dev/null)
    mv "$WORK/$suite"/flightsurf-repository_*.deb "$OUT/"
    ls "$OUT/flightsurf-repository_${version}_all.deb"
done
