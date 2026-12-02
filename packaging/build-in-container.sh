#!/bin/bash
# Builds the Debian packages inside the build image (packaging/Dockerfile.build)
# for the architecture of the container:
#   flightsurf-readsb and flightsurf-mlat-client from the pinned commits in
#   packaging/pins.env, and flightsurf-feeder (architecture all) when
#   BUILD_FEEDER=1. Also writes the source archives of the pinned commits.
# SUITE: the Debian / Raspberry Pi OS suite of the container (default: the
# first of DEBIAN_SUITES); the versions get its suffix (~deb13).
# The repository is mounted at /src (read only); results go to /out.
set -euo pipefail

SRC=${SRC:-/src}
OUT=${OUT:-/out}
WORK=$(mktemp -d)
# shellcheck source=packaging/pins.env
source "$SRC/packaging/pins.env"
# shellcheck source=packaging/suites.sh
source "$SRC/packaging/suites.sh"
SUITE=${SUITE:-${DEBIAN_SUITES%% *}}
SUFFIX=$(fs_deb_suffix "$SUITE")
mkdir -p "$OUT/source"
export DEB_BUILD_OPTIONS="noautodbgsym${DEB_BUILD_OPTIONS:+ $DEB_BUILD_OPTIONS}"
export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$SRC" log -1 --format=%ct 2>/dev/null || date +%s)}
DATE=$(date -R -d "@$SOURCE_DATE_EPOCH")

# changelog NAME VERSION TEXT: a one-entry debian/changelog.
changelog() {
    cat <<CHANGES
$1 ($2$SUFFIX) $SUITE; urgency=medium

  * $3

 -- $MAINTAINER  $DATE
CHANGES
}

# component NAME REPO COMMIT VERSION
component() {
    local name=$1 repo=$2 commit=$3 version=$4 dir="$WORK/$1" upstream_source
    echo "== $name $version ($commit)"
    git init -q "$dir"
    git -C "$dir" fetch -q --depth 1 "$repo" "$commit"
    git -C "$dir" checkout -q FETCH_HEAD
    [[ $(git -C "$dir" rev-parse HEAD) == "$commit" ]] || { echo "commit mismatch" >&2; exit 1; }
    # Source archive of exactly what is built (GPL: the corresponding source).
    git -C "$dir" archive --format=tar.gz --prefix="$name-$commit/" -o "$OUT/source/$name-${commit:0:12}.tar.gz" HEAD

    upstream_source=$(sed -n 's/^Source: //p' "$dir/debian/copyright" | head -n 1)
    {
        sed -n '1,/^$/p' "$dir/debian/copyright" | sed "s|^Source: .*|Source: $repo (commit $commit)\n Fork of $upstream_source|"
        echo "Files: debian/*"
        echo "Copyright: 2026 FlightSurf"
        echo "License: GPL-3+"
        echo
        sed '1,/^$/d' "$dir/debian/copyright"
    } >"$WORK/copyright"
    # Our packaging replaces the fork's debian/; git must not count that as a
    # local change ("-dirty" in the version readsb reports).
    git -C "$dir" ls-files -z debian | xargs -0 -r git -C "$dir" update-index --skip-worktree
    echo debian/ >>"$dir/.git/info/exclude"
    rm -rf "$dir/debian"
    cp -r "$SRC/packaging/$name/debian" "$dir/debian"
    mv "$WORK/copyright" "$dir/debian/copyright"
    sed -i "s|@MAINTAINER@|$MAINTAINER|" "$dir/debian/control"
    changelog "flightsurf-$name" "$version" "Pinned build of commit ${commit:0:12} (see SOURCE)." >"$dir/debian/changelog"
    cat >"$dir/debian/SOURCE" <<NOTE
flightsurf-$name $version is built from:
  $repo
  commit $commit
The source code of that commit is published next to the package as
$name-${commit:0:12}.tar.gz, and at:
  ${repo%.git}/tree/$commit
NOTE
    (cd "$dir" && dpkg-buildpackage -b -us -uc)
    mv "$WORK"/flightsurf-"$name"_*.deb "$OUT/"
}

component readsb "$READSB_REPO" "$READSB_COMMIT" "$READSB_VERSION"
component mlat-client "$MLAT_REPO" "$MLAT_COMMIT" "$MLAT_VERSION"

if [[ ${BUILD_FEEDER-} == 1 ]]; then
    echo "== feeder $FEEDER_VERSION"
    dir="$WORK/feeder"
    mkdir -p "$dir"
    tar -C "$SRC" --exclude=.git --exclude=dist --exclude=tests -cf - . | tar -C "$dir" -xf -
    sed -i "s|@MAINTAINER@|$MAINTAINER|" "$dir/debian/control"
    changelog flightsurf-feeder "$FEEDER_VERSION" "Release $FEEDER_VERSION." >"$dir/debian/changelog"
    (cd "$dir" && dpkg-buildpackage -b -us -uc)
    mv "$WORK"/flightsurf-feeder_*.deb "$OUT/"
fi

echo "== lintian"
lintian --fail-on error --suppress-tags no-manual-page,initial-upload-closes-no-bugs,changelog-file-missing-in-native-package "$OUT"/*.deb || {
    echo "lintian found errors" >&2
    exit 1
}
ls -l "$OUT"
