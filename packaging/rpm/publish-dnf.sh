#!/bin/bash
# Signs RPMs, adds them to a DNF repository directory and signs its metadata.
# Runs inside packaging/rpm/Dockerfile (rpmsign, createrepo_c, gpg):
#   publish-dnf.sh REPO_DIR RPM...
# REPO_DIR may hold the published repository: its packages are kept. The key
# is FS_SIGNING_KEY (fingerprint) in GNUPGHOME; FS_SIGNING_PASSPHRASE if it
# has one. FS_SIGNED_OUT: also copy the signed RPMs there (release assets; the
# published file of a fork package that is already published).
# Each RPM goes to the Fedora release of its dist tag (1.fc45: 45), which must
# be one of FEDORA_RELEASES. Layout:
#   fedora/<release>/<arch>/*.rpm  (noarch packages in every arch)
#   fedora/<release>/<arch>/repodata/repomd.xml(.asc)
#   RPM-GPG-KEY-flightsurf
set -euo pipefail

REPO=$1
shift
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
# shellcheck source=packaging/suites.sh
source "$SRC/packaging/suites.sh"
ARCHES=(x86_64 aarch64)
: "${FS_SIGNING_KEY:?set FS_SIGNING_KEY to the fingerprint of the signing key}"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

GPG_EXTRA="--batch"
GPG_SIGN=(gpg --batch --yes --local-user "$FS_SIGNING_KEY")
if [[ -n ${FS_SIGNING_PASSPHRASE-} ]]; then
    (umask 077 && printf '%s' "$FS_SIGNING_PASSPHRASE" >"$WORK/pass")
    GPG_EXTRA+=" --pinentry-mode loopback --passphrase-file $WORK/pass"
    GPG_SIGN+=(--pinentry-mode loopback --passphrase-file "$WORK/pass")
fi

for rpm in "$@"; do
    release=$(rpm -qp --qf '%{RELEASE}' "$rpm" 2>/dev/null)
    fedora=""
    [[ $release =~ \.fc([0-9]+)$ ]] && fedora=${BASH_REMATCH[1]}
    if [[ -z $fedora ]] || ! fs_in "$fedora" "$FEDORA_RELEASES"; then
        echo "ERROR: $rpm (release $release) is not for one of FEDORA_RELEASES ($FEDORA_RELEASES)." >&2
        exit 1
    fi
    name=$(rpm -qp --qf '%{NAME}' "$rpm" 2>/dev/null)
    arch=$(rpm -qp --qf '%{ARCH}' "$rpm" 2>/dev/null)
    published="$REPO/fedora/$fedora/$arch/$(basename "$rpm")"
    if [[ -e $published ]] && fs_fork_package "$name"; then
        echo "Already published, kept: $(basename "$rpm")"
        [[ -z ${FS_SIGNED_OUT-} ]] || { mkdir -p "$FS_SIGNED_OUT" && cp "$published" "$FS_SIGNED_OUT/"; }
        continue
    fi
    cp "$rpm" "$WORK/"
    signed="$WORK/$(basename "$rpm")"
    rpmsign --addsign --define "_gpg_name $FS_SIGNING_KEY" \
        --define "_gpg_sign_cmd_extra_args $GPG_EXTRA" "$signed" >/dev/null
    [[ -z ${FS_SIGNED_OUT-} ]] || { mkdir -p "$FS_SIGNED_OUT" && cp "$signed" "$FS_SIGNED_OUT/"; }
    for target in "${ARCHES[@]}"; do
        [[ $arch == noarch || $arch == "$target" ]] || continue
        dir="$REPO/fedora/$fedora/$target"
        mkdir -p "$dir"
        if [[ -e $dir/$(basename "$rpm") ]] && ! cmp -s "$signed" "$dir/$(basename "$rpm")"; then
            # Signatures differ between runs; compare the payload instead.
            # Assigned first: an unknown tag must stop here, not compare as equal.
            new=$(rpm -qp --nosignature --qf '%{PAYLOADSHA256}' "$signed")
            old=$(rpm -qp --nosignature --qf '%{PAYLOADSHA256}' "$dir/$(basename "$rpm")")
            if [[ $new != "$old" ]]; then
                echo "ERROR: $dir/$(basename "$rpm") is already published with different content; raise the version." >&2
                exit 1
            fi
            continue
        fi
        cp "$signed" "$dir/"
    done
done

for dir in "$REPO"/fedora/*/*/; do
    dir=${dir%/}
    [[ -d $dir ]] || continue
    createrepo_c --quiet --update "$dir"
    rm -f "$dir/repodata/repomd.xml.asc"
    "${GPG_SIGN[@]}" --armor --detach-sign -o "$dir/repodata/repomd.xml.asc" "$dir/repodata/repomd.xml"
done
gpg --batch --yes --armor --export "$FS_SIGNING_KEY" >"$REPO/RPM-GPG-KEY-flightsurf"
echo "Published $(find "$REPO" -name '*.rpm' | wc -l) RPM files; signed with $FS_SIGNING_KEY."
