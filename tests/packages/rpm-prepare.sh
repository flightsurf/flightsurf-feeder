#!/bin/bash
# Runs in the RPM build image for tests/packages/rpm.sh: throwaway keys, the
# flightsurf-repository RPM for a local address, a newer flightsurf-feeder,
# and the repository variants the tests serve:
#   good      packages and metadata signed with the throwaway key
#   upgrade   good plus the newer flightsurf-feeder
#   badsig    metadata (repomd.xml.asc) signed with another key
#   unsigned  no metadata signature
#   badpkg    flightsurf-feeder signed with another key, metadata signed well
# Never use these keys for anything else.
#   rpm-prepare.sh WORK_DIR RPM...
set -euo pipefail

WORK=$1
shift
SRC=/src
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
export GNUPGHOME="$WORK/gnupg"
rm -rf "$GNUPGHOME" "$WORK"/rpm-* "$WORK/rpms"
mkdir -p "$WORK/rpms"
mkdir -m 0700 "$GNUPGHOME"

key() {
    gpg --batch --pinentry-mode loopback --passphrase '' \
        --quick-gen-key "$1" rsa3072 sign 1d >/dev/null 2>&1
    gpg --batch --with-colons --list-keys "$1" | awk -F: '/^fpr/ { print $10; exit }'
}
GOOD=$(key "FlightSurf THROWAWAY test key <test@invalid>")
ROGUE=$(key "Rogue THROWAWAY test key <rogue@invalid>")
gpg --batch --armor --export "$GOOD" >"$WORK/test-key.asc"

FS_RPM_REPOSITORY_URL=http://127.0.0.1:8080/rpm bash "$SRC/packaging/rpm/build-repository.sh" "$WORK/test-key.asc" "$WORK/rpms"
cp "$@" "$WORK/rpms/"

# A newer flightsurf-feeder, built from the same sources.
TOP=$(mktemp -d)
mkdir -p "$TOP/SOURCES"
v2="${FEEDER_VERSION%-*}.1"
tar -C "$SRC" --exclude=.git --exclude=dist --exclude=tests \
    --transform "s|^\.|flightsurf-feeder-$v2|" -czf "$TOP/SOURCES/flightsurf-feeder-$v2.tar.gz" .
rpmbuild -bb --define "_topdir $TOP" --define "fs_version $v2" "$SRC/packaging/rpm/flightsurf-feeder.spec" >/dev/null 2>&1
find "$TOP/RPMS" -name '*.rpm' -exec mv {} "$WORK/" \;

publish() { FS_SIGNING_KEY=$1 bash "$SRC/packaging/rpm/publish-dnf.sh" "$2" "${@:3}"; }
publish "$GOOD" "$WORK/rpm-good" "$WORK"/rpms/*.rpm

# conflicting RPM: prints an RPM with the same name and other content.
conflicting() {
    local top
    top=$(mktemp -d)
    rpm -qp --qf 'Name: %{NAME}\nVersion: %{VERSION}\nRelease: %{RELEASE}\n' "$1" >"$top/test.spec"
    [[ $(rpm -qp --qf '%{ARCH}' "$1") != noarch ]] || echo 'BuildArch: noarch' >>"$top/test.spec"
    printf '%s\n' 'Summary: Test' 'License: GPL-3.0-or-later' '%description' 'Test.' \
        '%install' 'mkdir -p %{buildroot}/usr/share' 'echo changed >%{buildroot}/usr/share/fs-test' \
        '%files' '/usr/share/fs-test' >>"$top/test.spec"
    rpmbuild -bb --define "_topdir $top" --define 'debug_package %{nil}' "$top/test.spec" >/dev/null 2>&1
    ls "$top"/RPMS/*/"$(basename "$1")"
}
# A rebuilt fork package keeps the published file, also as the release asset;
# any other package with changed content is refused.
mlat=$(ls "$WORK"/rpms/flightsurf-mlat-client-*.rpm)
published=$(ls "$WORK"/rpm-good/fedora/*/*/"$(basename "$mlat")")
before=$(sha256sum <"$published")
rebuilt=$(conflicting "$mlat")
FS_SIGNED_OUT="$WORK/signed" publish "$GOOD" "$WORK/rpm-good" "$rebuilt"
[[ $(sha256sum <"$published") == "$before" ]]
cmp "$published" "$WORK/signed/$(basename "$mlat")"
changed=$(conflicting "$(ls "$WORK"/rpms/flightsurf-feeder-*.rpm)")
if publish "$GOOD" "$WORK/rpm-good" "$changed"; then
    echo 'ERROR: conflicting feeder package was accepted' >&2
    exit 1
fi

cp -a "$WORK/rpm-good" "$WORK/rpm-upgrade"
publish "$GOOD" "$WORK/rpm-upgrade" "$WORK"/flightsurf-feeder-"$v2"-*.rpm

cp -a "$WORK/rpm-good" "$WORK/rpm-badsig"
for asc in "$WORK"/rpm-badsig/fedora/*/*/repodata/repomd.xml.asc; do
    gpg --batch --yes --local-user "$ROGUE" --armor --detach-sign -o "$asc" "${asc%.asc}"
done

cp -a "$WORK/rpm-good" "$WORK/rpm-unsigned"
rm "$WORK"/rpm-unsigned/fedora/*/*/repodata/repomd.xml.asc

mkdir -p "$WORK/rogue"
cp "$WORK"/rpms/flightsurf-feeder-*.rpm "$WORK/rogue/"
rm -rf "$WORK/rpm-badpkg"
publish "$ROGUE" "$WORK/rpm-badpkg" "$WORK"/rogue/*.rpm
others=()
for rpm in "$WORK"/rpms/*.rpm; do
    [[ $(basename "$rpm") == flightsurf-feeder-* ]] || others+=("$rpm")
done
publish "$GOOD" "$WORK/rpm-badpkg" "${others[@]}"
for dir in "$WORK"/rpm-badpkg/fedora/*/*/; do
    createrepo_c --quiet --update "$dir"
    gpg --batch --yes --local-user "$GOOD" --armor --detach-sign -o "$dir/repodata/repomd.xml.asc" "$dir/repodata/repomd.xml"
done
chmod -R a+rX "$WORK"
