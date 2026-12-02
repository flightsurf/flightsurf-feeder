#!/bin/bash
# Builds the Fedora RPMs inside packaging/rpm/Dockerfile for the container's
# architecture: flightsurf-readsb and flightsurf-mlat-client from the pinned
# commits, and flightsurf-feeder (noarch) when BUILD_FEEDER=1.
# The repository is mounted at /src (read only); results go to /out.
set -euo pipefail

SRC=${SRC:-/src}
OUT=${OUT:-/out}
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
TOP=$(mktemp -d)
mkdir -p "$TOP"/{SOURCES,SPECS,BUILD,RPMS,SRPMS} "$OUT/source"

# rpm_version 3.16.21+fs.d6cfb8a-1 -> 3.16.21^fs.d6cfb8a (a snapshot after 3.16.21)
rpm_version() { local v=${1%-*}; printf '%s\n' "${v/+/^}"; }

rpmbuild_spec() {
    rpmbuild -bb --define "_topdir $TOP" "$@"
}

# component NAME REPO COMMIT VERSION
component() {
    local name=$1 repo=$2 commit=$3 version dir="$TOP/git-$1"
    version=$(rpm_version "$4")
    echo "== flightsurf-$name $version ($commit)"
    git init -q "$dir"
    git -C "$dir" fetch -q --depth 1 "$repo" "$commit"
    [[ $(git -C "$dir" rev-parse FETCH_HEAD) == "$commit" ]] || { echo "commit mismatch" >&2; exit 1; }
    git -C "$dir" archive --format=tar.gz --prefix="$name-$commit/" -o "$TOP/SOURCES/$name-$commit.tar.gz" FETCH_HEAD
    cp "$TOP/SOURCES/$name-$commit.tar.gz" "$OUT/source/$name-${commit:0:12}.tar.gz"
    cat >"$TOP/SOURCES/SOURCE" <<NOTE
flightsurf-$name $version is built from:
  $repo
  commit $commit
The source code of that commit is published next to the package as
$name-${commit:0:12}.tar.gz, and at:
  ${repo%.git}/tree/$commit
NOTE
    cp "$SRC/packaging/rpm/mlat-client.launcher" "$TOP/SOURCES/"
    rpmbuild_spec --define "fs_version $version" --define "fs_commit $commit" \
        --define "fs_upstream ${version%%^*}" "$SRC/packaging/rpm/flightsurf-$name.spec"
}

component readsb "$READSB_REPO" "$READSB_COMMIT" "$READSB_VERSION"
component mlat-client "$MLAT_REPO" "$MLAT_COMMIT" "$MLAT_VERSION"

if [[ ${BUILD_FEEDER-} == 1 ]]; then
    version=$(rpm_version "$FEEDER_VERSION")
    echo "== flightsurf-feeder $version"
    tar -C "$SRC" --exclude=.git --exclude=dist --exclude=tests \
        --transform "s|^\.|flightsurf-feeder-$version|" -czf "$TOP/SOURCES/flightsurf-feeder-$version.tar.gz" .
    rpmbuild_spec --define "fs_version $version" "$SRC/packaging/rpm/flightsurf-feeder.spec"
fi

find "$TOP/RPMS" -name '*.rpm' -exec mv {} "$OUT/" \;
echo "== rpmlint"
rpmlint -c "$SRC/packaging/rpm/rpmlint.toml" "$OUT"/*.rpm || {
    echo "rpmlint found errors" >&2
    exit 1
}
ls -l "$OUT"
