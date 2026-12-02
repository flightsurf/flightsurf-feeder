#!/bin/bash
# Builds the flightsurf-repository RPM (DNF repository file and public key)
# inside packaging/rpm/Dockerfile:
#   build-repository.sh PUBLIC_KEY OUT_DIR
# Built per Fedora release (the container's: its .fcNN dist tag); the
# repository file is the same for all ($releasever).
# FS_RPM_REPOSITORY_URL overrides RPM_REPOSITORY_URL from pins.env (tests).
set -euo pipefail

KEY=$1
OUT=$2
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
URL=${FS_RPM_REPOSITORY_URL:-$RPM_REPOSITORY_URL}
TOP=$(mktemp -d)
trap 'rm -rf "$TOP"' EXIT
mkdir -p "$TOP/SOURCES"

export GNUPGHOME="$TOP/gnupg"
mkdir -m 0700 "$GNUPGHOME"
if gpg --batch --show-keys --with-colons "$KEY" | grep -q '^sec'; then
    echo "ERROR: $KEY holds a secret key; give the public key only." >&2
    exit 1
fi
gpg --batch --import "$KEY" 2>/dev/null
gpg --batch --armor --export >"$TOP/SOURCES/RPM-GPG-KEY-flightsurf"
sed "s|@URL@|$URL|" "$SRC/packaging/rpm/flightsurf.repo.in" >"$TOP/SOURCES/flightsurf.repo"
rpmbuild -bb --define "_topdir $TOP" --define "fs_version $REPOSITORY_VERSION" \
    "$SRC/packaging/rpm/flightsurf-repository.spec" >/dev/null
mkdir -p "$OUT"
find "$TOP/RPMS" -name '*.rpm' -exec mv {} "$OUT/" \;
ls "$OUT"/flightsurf-repository-*.rpm
