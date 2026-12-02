#!/bin/bash
# Runs in the build image for tests/packages/repo.sh: makes a throwaway
# signing key, the flightsurf-repository package for a local address, and the
# repository variants the tests serve:
#   good       signed with the throwaway key
#   badsig     InRelease and Release.gpg signed with another key
#   unsigned   no signatures
#   tampered   Packages changed after signing
#   upgrade    good plus a newer flightsurf-feeder, signed again
# Never use these keys for anything else.
#   [SUITE=bookworm] repo-prepare.sh WORK_DIR DEB...
# SUITE: the suite under test (default: the first of DEBIAN_SUITES).
set -euo pipefail

WORK=$1
shift
SRC=/src
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
# shellcheck source=packaging/suites.sh
source "$SRC/packaging/suites.sh"
SUITE=${SUITE:-${DEBIAN_SUITES%% *}}
export GNUPGHOME="$WORK/gnupg"
rm -rf "$GNUPGHOME" "$WORK"/repo-* "$WORK"/debs "$WORK"/flightsurf-feeder_*.deb
mkdir -p "$WORK"
mkdir -m 0700 "$GNUPGHOME"
mkdir -p "$WORK/debs"

key() {
    gpg --batch --pinentry-mode loopback --passphrase '' \
        --quick-gen-key "$1" rsa3072 sign 1d >/dev/null 2>&1
    gpg --batch --with-colons --list-keys "$1" | awk -F: '/^fpr/ { print $10; exit }'
}
GOOD=$(key "FlightSurf THROWAWAY test key <test@invalid>")
ROGUE=$(key "Rogue THROWAWAY test key <rogue@invalid>")
gpg --batch --armor --export "$GOOD" >"$WORK/test-key.asc"

FS_REPOSITORY_URL=http://127.0.0.1:8080/apt bash "$SRC/packaging/repository/build.sh" "$WORK/test-key.asc" "$WORK/debs" "$SUITE"
cp "$@" "$WORK/debs/"

# The same feeder for another suite: in the shared pool, not in this suite's index.
for other in $DEBIAN_SUITES; do [[ $other == "$SUITE" ]] || break; done
fs_deb_suffix "$other" >"$WORK/other-suffix"
feeder=$(ls "$WORK"/debs/flightsurf-feeder_*_all.deb)
rm -rf "$WORK/other" && dpkg-deb -R "$feeder" "$WORK/other"
sed -i "s/^Version: \(.*\)~deb[0-9]*$/Version: \1$(cat "$WORK/other-suffix")/" "$WORK/other/DEBIAN/control"
other_deb="$WORK/flightsurf-feeder_$(dpkg-deb -f "$feeder" Version | sed 's/~deb[0-9]*$//')$(cat "$WORK/other-suffix")_all.deb"
dpkg-deb -b "$WORK/other" "$other_deb" >/dev/null

FS_SIGNING_KEY=$GOOD bash "$SRC/packaging/repository/publish-apt.sh" "$WORK/repo-good" "$WORK"/debs/*.deb "$other_deb"

# A package without a suite suffix is refused.
rm -rf "$WORK/nosuffix" && dpkg-deb -R "$feeder" "$WORK/nosuffix"
sed -i 's/^Version: \(.*\)~deb[0-9]*$/Version: \1/' "$WORK/nosuffix/DEBIAN/control"
dpkg-deb -b "$WORK/nosuffix" "$WORK/nosuffix.deb" >/dev/null
if FS_SIGNING_KEY=$GOOD bash "$SRC/packaging/repository/publish-apt.sh" "$WORK/repo-nosuffix" "$WORK/nosuffix.deb" 2>/dev/null; then
    echo 'ERROR: a package without a suite suffix was accepted' >&2
    exit 1
fi

cp -a "$WORK/repo-good" "$WORK/repo-badsig"
R="$WORK/repo-badsig/dists/$SUITE"
gpg --batch --yes --local-user "$ROGUE" --clearsign -o "$R/InRelease" "$R/Release"
gpg --batch --yes --local-user "$ROGUE" --armor --detach-sign -o "$R/Release.gpg" "$R/Release"

cp -a "$WORK/repo-good" "$WORK/repo-unsigned"
rm "$WORK/repo-unsigned/dists/$SUITE/InRelease" "$WORK/repo-unsigned/dists/$SUITE/Release.gpg"

cp -a "$WORK/repo-good" "$WORK/repo-tampered"
for f in "$WORK"/repo-tampered/dists/"$SUITE"/main/binary-*/Packages; do
    sed -i 's/^Description: .*/Description: tampered/' "$f"
    gzip -9nkf "$f"
done

# The same feeder with a higher version, added to a copy of the good repository.
feeder=$(ls "$WORK"/debs/flightsurf-feeder_*_all.deb)
rm -rf "$WORK/v2" && dpkg-deb -R "$feeder" "$WORK/v2"
sed -i 's/^Version: .*/&+repo1/' "$WORK/v2/DEBIAN/control"
dpkg-deb -b "$WORK/v2" "$WORK/flightsurf-feeder-v2.deb" >/dev/null
v2="$WORK/flightsurf-feeder_$(dpkg-deb -f "$WORK/flightsurf-feeder-v2.deb" Version)_all.deb"
mv "$WORK/flightsurf-feeder-v2.deb" "$v2"
cp -a "$WORK/repo-good" "$WORK/repo-upgrade"
FS_SIGNING_KEY=$GOOD bash "$SRC/packaging/repository/publish-apt.sh" "$WORK/repo-upgrade" "$v2"

# A later feeder release must be able to republish the same repository package.
# Vary ambient timestamps and timezone; the package version owns its build time.
sleep 2
SOURCE_DATE_EPOCH=1800000000 TZ=Pacific/Honolulu FS_REPOSITORY_URL=http://127.0.0.1:8080/apt \
    bash "$SRC/packaging/repository/build.sh" "$WORK/test-key.asc" "$WORK/rebuild" "$SUITE"
original=$(ls "$WORK"/debs/flightsurf-repository_*_all.deb)
rebuilt=$(ls "$WORK"/rebuild/flightsurf-repository_*_all.deb)
cmp "$original" "$rebuilt"
FS_SIGNING_KEY=$GOOD bash "$SRC/packaging/repository/publish-apt.sh" "$WORK/repo-good" "$rebuilt"

# Changed content at an existing filename must still be rejected.
dpkg-deb -R "$rebuilt" "$WORK/conflicting"
echo '# changed' >>"$WORK/conflicting/etc/apt/sources.list.d/flightsurf.sources"
mkdir "$WORK/conflict"
dpkg-deb -b "$WORK/conflicting" "$WORK/conflict/$(basename "$rebuilt")" >/dev/null
if FS_SIGNING_KEY=$GOOD bash "$SRC/packaging/repository/publish-apt.sh" "$WORK/repo-good" "$WORK/conflict/$(basename "$rebuilt")"; then
    echo 'ERROR: conflicting repository package was accepted' >&2
    exit 1
fi

# A rebuilt fork package (same version, other content) keeps the published file.
mlat=$(ls "$WORK"/debs/flightsurf-mlat-client_*.deb)
published="$WORK/repo-good/pool/main/flightsurf-mlat-client/$(basename "$mlat")"
dpkg-deb -R "$mlat" "$WORK/mlat"
echo changed >>"$WORK/mlat/usr/share/doc/flightsurf-mlat-client/SOURCE"
dpkg-deb -b "$WORK/mlat" "$WORK/conflict/$(basename "$mlat")" >/dev/null
FS_SIGNING_KEY=$GOOD bash "$SRC/packaging/repository/publish-apt.sh" "$WORK/repo-good" "$WORK/conflict/$(basename "$mlat")"
cmp "$mlat" "$published"

chmod -R a+rX "$WORK"
