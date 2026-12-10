#!/bin/bash
# FlightSurf feeder installer: https://flightsurf.io/feed.sh redirects here.
#   curl -fsSL https://flightsurf.io/feed.sh | sudo bash
# - Already installed from the packages: upgrades them, then runs the setup.
# - Supported system (Debian / Raspberry Pi OS trixie or bookworm on amd64,
#   arm64 or armhf; Fedora 45 or 44 on x86_64 or aarch64): checks the
#   repository key against the fingerprint pinned below, installs
#   flightsurf-repository and flightsurf-feeder, then runs the setup. A script
#   install is migrated by the package.
# - Any other system: the script install (clone + setup.sh).
# The lists follow DEBIAN_SUITES / FEDORA_RELEASES in packaging/pins.env.
set -euo pipefail

# Fingerprint of the repository signing key. It must equal the release
# environment's APT_SIGNING_FINGERPRINT (packaging/REPOSITORY.md). If it is
# empty, every system takes the script install (hosts already on the packages
# still upgrade).
FS_KEY_FINGERPRINT="8BCE22B00E4D17D6CC62B87F8857670BB495CFAA"

DEB_SUITES="trixie bookworm"
DEB_ARCHES="amd64 arm64 armhf"
FEDORA_RELEASES="45 44"
FEDORA_ARCHES="x86_64 aarch64"
APT_URL=${FS_APT_URL:-https://flightsurf.github.io/flightsurf-feeder/apt}
RPM_URL=${FS_RPM_URL:-https://flightsurf.github.io/flightsurf-feeder/rpm}
REPO=${FS_INSTALL_REPO:-https://github.com/flightsurf/flightsurf-feeder.git}
BRANCH="main"
IPATH=/usr/local/share/flightsurf
PACKAGES="flightsurf-feeder flightsurf-readsb flightsurf-mlat-client flightsurf-repository"
TMP=""

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# fs_detect OS_RELEASE_FILE ARCH: prints "debian SUITE ARCH", "fedora RELEASE
# ARCH" or "unsupported NAME ARCH".
fs_detect() {
    local file=$1 arch=$2 ID="" VERSION_CODENAME="" VERSION_ID="" PRETTY_NAME=""
    # shellcheck source=/dev/null
    [[ -r $file ]] && source "$file"
    case $ID in
        debian | raspbian)
            if [[ " $DEB_SUITES " == *" $VERSION_CODENAME "* && -n $VERSION_CODENAME \
                && " $DEB_ARCHES " == *" $arch "* ]]; then
                echo "debian $VERSION_CODENAME $arch"
                return
            fi
            ;;
        fedora)
            if [[ " $FEDORA_RELEASES " == *" $VERSION_ID "* && -n $VERSION_ID \
                && " $FEDORA_ARCHES " == *" $arch "* ]]; then
                echo "fedora $VERSION_ID $arch"
                return
            fi
            ;;
    esac
    local name=${PRETTY_NAME:-${ID:-unknown}}
    echo "unsupported ${name// /_} $arch"
}

# fs_check_key KEYFILE FINGERPRINT: every primary key in KEYFILE has exactly
# FINGERPRINT (an empty FINGERPRINT never matches).
fs_check_key() {
    local file=$1 want=$2 home fprs
    [[ -n $want ]] || { echo "no fingerprint pinned" >&2; return 1; }
    home=$(mktemp -d)
    fprs=$(GNUPGHOME=$home gpg --batch --show-keys --with-colons "$file" 2>/dev/null \
        | awk -F: '$1 == "pub" { p = 1; next } $1 == "fpr" && p { print $10; p = 0 }') || true
    rm -rf "$home"
    if [[ -z $fprs ]]; then
        echo "$file holds no key" >&2
        return 1
    fi
    if [[ $(sort -u <<<"$fprs") != "${want^^}" ]]; then
        echo "key fingerprint $(tr '\n' ' ' <<<"$fprs")does not match $want" >&2
        return 1
    fi
}

# fs_check_url URL: HTTPS only (plain HTTP to this machine for tests).
fs_check_url() {
    case $1 in
        https://* | http://127.0.0.1[:/]* | http://localhost[:/]*) ;;
        *) die "refusing $1: HTTPS only" ;;
    esac
}

# fs_fetch URL OUT
fs_fetch() {
    fs_check_url "$1"
    if command -v curl &>/dev/null; then
        curl -fsSL --retry 2 -o "$2" "$1"
    elif command -v wget &>/dev/null; then
        wget -q -O "$2" "$1"
    else
        die "neither curl nor wget is installed"
    fi
}

fs_arch() {
    if command -v dpkg &>/dev/null; then dpkg --print-architecture; else uname -m; fi
}

fs_packaged() {
    if dpkg-query -W -f='${Status}' flightsurf-feeder 2>/dev/null | grep -q 'ok installed'; then
        echo deb
    elif rpm -q flightsurf-feeder &>/dev/null; then
        echo rpm
    else
        return 1
    fi
}

fs_apt_install() {
    local progress=false
    if [[ -t 1 && ${TERM:-dumb} != dumb ]]; then
        progress=true
    fi
    apt-get -o "Dpkg::Progress-Fancy=$progress" install "$@"
}

fs_upgrade() {
    say "FlightSurf packages are installed: upgrading them."
    if [[ $1 == deb ]]; then
        apt-get update
        # shellcheck disable=SC2086 # one package per word
        fs_apt_install -y --only-upgrade $PACKAGES
    else
        dnf -y upgrade 'flightsurf-*'
    fi
}

# fs_install_deb SUITE: flightsurf-repository through a temporary source and
# keyring, then flightsurf-feeder from the configured repository.
fs_install_deb() {
    local suite=$1 opts
    command -v gpg &>/dev/null || { apt-get update && fs_apt_install -y gnupg; }
    command -v curl &>/dev/null || command -v wget &>/dev/null || fs_apt_install -y curl ca-certificates
    fs_fetch "$APT_URL/flightsurf-archive-keyring.gpg" "$TMP/keyring.gpg"
    fs_check_key "$TMP/keyring.gpg" "$FS_KEY_FINGERPRINT" || die "the repository key is not FlightSurf's; nothing was changed."
    # apt reads the keyring as its unprivileged user.
    chmod 0755 "$TMP" && chmod 0644 "$TMP/keyring.gpg"
    mkdir -p "$TMP/parts"
    echo "deb [signed-by=$TMP/keyring.gpg] $APT_URL $suite main" >"$TMP/sources.list"
    opts=(-o "Dir::Etc::SourceList=$TMP/sources.list" -o "Dir::Etc::SourceParts=$TMP/parts" -o APT::Get::List-Cleanup=0)
    apt-get "${opts[@]}" update
    fs_apt_install "${opts[@]}" -y flightsurf-repository
    apt-get update
    fs_apt_install -y flightsurf-feeder
}

# fs_install_rpm RELEASE ARCH
fs_install_rpm() {
    local release=$1 arch=$2
    fs_fetch "$RPM_URL/RPM-GPG-KEY-flightsurf" "$TMP/RPM-GPG-KEY-flightsurf"
    fs_check_key "$TMP/RPM-GPG-KEY-flightsurf" "$FS_KEY_FINGERPRINT" || die "the repository key is not FlightSurf's; nothing was changed."
    rpm --import "$TMP/RPM-GPG-KEY-flightsurf"
    fs_check_url "$RPM_URL"
    dnf -y install --repofrompath="flightsurf-setup,$RPM_URL/fedora/$release/$arch" --repo=flightsurf-setup \
        --setopt=flightsurf-setup.gpgcheck=1 --setopt=flightsurf-setup.repo_gpgcheck=1 \
        --setopt="flightsurf-setup.gpgkey=file://$TMP/RPM-GPG-KEY-flightsurf" flightsurf-repository
    dnf -y install flightsurf-feeder
}

# fs_setup: the interactive setup on the terminal; its exit code is passed
# through (3: failed to activate, 4: saved, start later).
fs_setup() {
    if ! { : </dev/tty; } 2>/dev/null; then
        say "No terminal for the setup. Run it now:"
        say "  sudo flightsurf-feeder setup"
        exit 0
    fi
    local rc=0
    flightsurf-feeder setup </dev/tty || rc=$?
    exit "$rc"
}

getGIT() {
    # getGIT $REPO $BRANCH $TARGET (directory)
    if [[ -z "$1" ]] || [[ -z "$2" ]] || [[ -z "$3" ]]; then echo "getGIT wrong usage, check your script or tell the author!" 1>&2; return 1; fi
    local REPO="$1" BRANCH="$2" TARGET="$3" tmp=/tmp/getGIT-tmp.$RANDOM.$RANDOM
    if cd "$TARGET" &>/dev/null && [[ $(git remote get-url origin) == "$REPO" ]] && git fetch --depth 1 origin "$BRANCH" && git reset --hard FETCH_HEAD; then return 0; fi
    if ! cd /tmp || ! rm -rf "$TARGET"; then return 1; fi
    if git clone --depth 1 --single-branch --branch "$2" "$1" "$3"; then return 0; fi
    if wget -O "$tmp" "${REPO%".git"}/archive/$BRANCH.zip" && unzip "$tmp" -d "$tmp.folder"; then
        if mv -fT "$tmp.folder/$(ls "$tmp.folder")" "$TARGET"; then rm -rf "$tmp" "$tmp.folder"; return 0; fi
    fi
    rm -rf "$tmp" "$tmp.folder"; return 1
}

# script_install: the install script (clone of this repository + setup.sh).
script_install() {
    mkdir -p "$IPATH"
    if ! command -v git &>/dev/null || ! command -v wget &>/dev/null || ! command -v unzip &>/dev/null; then
        apt-get update || true; apt-get install -y --no-install-recommends --no-install-suggests git wget unzip || true
    fi
    getGIT "$REPO" "$BRANCH" "$IPATH/git"
    cd "$IPATH/git"
    bash "$IPATH/git/setup.sh"
}

main() {
    if [[ $(id -u) != 0 ]]; then
        echo -e "\033[33m"
        echo "This script must be run using sudo or as root."
        echo -e "\033[37m"
        exit 1
    fi
    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT

    local kind os version arch
    if kind=$(fs_packaged); then
        fs_upgrade "$kind"
        fs_setup
    fi
    read -r os version arch < <(fs_detect "${FS_OS_RELEASE:-/etc/os-release}" "$(fs_arch)")
    if [[ $os == unsupported ]]; then
        say "No FlightSurf packages for ${version//_/ } ($arch): using the install script."
        script_install
        return
    fi
    if [[ -z $FS_KEY_FINGERPRINT ]]; then
        say "The FlightSurf packages are not released yet: using the install script."
        script_install
        return
    fi
    say "Installing the FlightSurf packages for $os $version ($arch)."
    if [[ $os == debian ]]; then
        fs_install_deb "$version"
    else
        fs_install_rpm "$version" "$arch"
    fi
    fs_setup
}

main "$@"
