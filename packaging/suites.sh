#!/bin/bash
# Releases of the packages (sourced after packaging/pins.env; also inside the
# build containers):
#   fs_deb_suffix SUITE    the version suffix of the Debian packages built for
#                          SUITE (~deb13): one pool holds every suite, and a
#                          system upgraded to the next suite upgrades them.
#   fs_suite               keeps FS_SUITE from the environment or sets it to
#                          the first of DEBIAN_SUITES, and checks it is one.
#   fs_fedora              the same for FS_FEDORA_RELEASE and FEDORA_RELEASES.
fs_deb_suffix() {
    case $1 in
        (forky) echo '~deb14' ;;
        (trixie) echo '~deb13' ;;
        (bookworm) echo '~deb12' ;;
        (*)
            echo "unknown Debian suite: $1 (add its suffix to packaging/suites.sh)" >&2
            return 2
            ;;
    esac
}

# fs_fork_package NAME: built from a pinned fork commit. Every release rebuilds
# these, but the build time is part of the package: when the version is already
# published, publishing keeps the published file.
fs_fork_package() { [[ $1 == flightsurf-readsb || $1 == flightsurf-mlat-client ]]; }

# fs_in WORD LIST: WORD is one of the words of LIST.
fs_in() { [[ " $2 " == *" $1 "* ]]; }

fs_suite() {
    FS_SUITE=${FS_SUITE:-${DEBIAN_SUITES%% *}}
    fs_in "$FS_SUITE" "$DEBIAN_SUITES" || {
        echo "unknown suite: $FS_SUITE (DEBIAN_SUITES: $DEBIAN_SUITES)" >&2
        return 2
    }
    export FS_SUITE
}

fs_fedora() {
    FS_FEDORA_RELEASE=${FS_FEDORA_RELEASE:-${FEDORA_RELEASES%% *}}
    fs_in "$FS_FEDORA_RELEASE" "$FEDORA_RELEASES" || {
        echo "unknown Fedora release: $FS_FEDORA_RELEASE (FEDORA_RELEASES: $FEDORA_RELEASES)" >&2
        return 2
    }
    export FS_FEDORA_RELEASE
}
