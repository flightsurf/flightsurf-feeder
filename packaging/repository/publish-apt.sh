#!/bin/bash
# Adds Debian packages to an APT repository directory and signs its metadata.
# Runs in the build image (packaging/Dockerfile.build: apt-ftparchive, gpg):
#   publish-apt.sh REPO_DIR DEB...
# REPO_DIR may already hold the published repository: its packages are kept
# (older versions stay installable). Each package belongs to the suite of its
# version suffix (~deb13: packaging/suites.sh); every suite of DEBIAN_SUITES
# and RASPIOS_SUITES gets its own signed index over the shared pool. The
# signing key is FS_SIGNING_KEY (a fingerprint) in GNUPGHOME. Layout:
#   pool/main/<package>/<file>.deb            (all suites)
#   dists/<suite>/{Release,InRelease,Release.gpg}
#   dists/<suite>/main/binary-<arch>/Packages(.gz)
#   flightsurf-archive-keyring.gpg / .asc   (the public key)
set -euo pipefail

REPO=$1
shift
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
# shellcheck source=packaging/suites.sh
source "$SRC/packaging/suites.sh"
SUITES=()
for suite in $DEBIAN_SUITES $RASPIOS_SUITES; do
    fs_in "$suite" "${SUITES[*]-}" || SUITES+=("$suite")
done
ARCHES=(amd64 arm64 armhf)
: "${FS_SIGNING_KEY:?set FS_SIGNING_KEY to the fingerprint of the signing key}"

mkdir -p "$REPO/pool/main"
suffixes=""
for suite in "${SUITES[@]}"; do suffixes+=" $(fs_deb_suffix "$suite")"; done
for deb in "$@"; do
    name=$(dpkg-deb -f "$deb" Package)
    version=$(dpkg-deb -f "$deb" Version)
    # The suffix may be followed by a +local part (0.1.0-1~deb13+fix1).
    if ! [[ $version =~ (~deb[0-9]+)(\+[^~]*)?$ ]] || ! fs_in "${BASH_REMATCH[1]}" "$suffixes"; then
        echo "ERROR: $deb ($version) has no suite suffix ($suffixes)." >&2
        exit 1
    fi
    mkdir -p "$REPO/pool/main/$name"
    # A published file never changes: a rebuilt fork package is skipped, any
    # other package with the same name and different content is an error.
    target="$REPO/pool/main/$name/$(basename "$deb")"
    if [[ -e $target ]] && fs_fork_package "$name"; then
        echo "Already published, kept: $(basename "$deb")"
        continue
    fi
    if [[ -e $target ]] && ! cmp -s "$deb" "$target"; then
        echo "ERROR: $target is already published with different content; raise the version." >&2
        exit 1
    fi
    cp "$deb" "$target"
done

cd "$REPO"
# A passphrase, if the key has one, comes from FS_SIGNING_PASSPHRASE. SHA512:
# apt's sqv (Debian 13) rejects SHA-1 signatures.
SIGN=(gpg --batch --yes --digest-algo SHA512 --local-user "$FS_SIGNING_KEY")
[[ -z ${FS_SIGNING_PASSPHRASE-} ]] || SIGN+=(--pinentry-mode loopback --passphrase-fd 3)
for suite in "${SUITES[@]}"; do
    suffix=$(fs_deb_suffix "$suite")
    for arch in "${ARCHES[@]}"; do
        dir="dists/$suite/main/binary-$arch"
        mkdir -p "$dir"
        # Only this suite's packages (its suffix in the version, as above).
        apt-ftparchive --arch "$arch" packages pool/main \
            | awk -v re="^Version: .*$suffix([+][^~]*)?\$" 'BEGIN { RS = ""; ORS = "\n\n" }
                { n = split($0, lines, "\n")
                  for (i = 1; i <= n; i++) if (lines[i] ~ re) { print; break } }' >"$dir/Packages"
        gzip -9nkf "$dir/Packages"
    done
    apt-ftparchive \
        -o APT::FTPArchive::Release::Origin=FlightSurf \
        -o APT::FTPArchive::Release::Label=FlightSurf \
        -o APT::FTPArchive::Release::Suite="$suite" \
        -o APT::FTPArchive::Release::Codename="$suite" \
        -o APT::FTPArchive::Release::Architectures="${ARCHES[*]}" \
        -o APT::FTPArchive::Release::Components=main \
        -o APT::FTPArchive::Release::Description="FlightSurf feeder packages for $suite" \
        release "dists/$suite" >"dists/$suite/Release.new"
    mv "dists/$suite/Release.new" "dists/$suite/Release"
    rm -f "dists/$suite/InRelease" "dists/$suite/Release.gpg"
    "${SIGN[@]}" --clearsign -o "dists/$suite/InRelease" "dists/$suite/Release" 3<<<"${FS_SIGNING_PASSPHRASE-}"
    "${SIGN[@]}" --armor --detach-sign -o "dists/$suite/Release.gpg" "dists/$suite/Release" 3<<<"${FS_SIGNING_PASSPHRASE-}"
    echo "dists/$suite: $(grep -c '^Package:' dists/"$suite"/main/binary-*/Packages | awk -F: '{ n += $2 } END { print n }') package entries."
done
gpg --batch --yes --export "$FS_SIGNING_KEY" >flightsurf-archive-keyring.gpg
gpg --batch --yes --armor --export "$FS_SIGNING_KEY" >flightsurf-archive-keyring.asc
gpg --batch --with-colons --fingerprint "$FS_SIGNING_KEY" | awk -F: '/^fpr/ { print $10; exit }' >KEY-FINGERPRINT.txt
echo "Published $(find pool -name '*.deb' | wc -l) packages; signed with $(cat KEY-FINGERPRINT.txt)."
