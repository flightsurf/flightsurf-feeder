#!/bin/bash

#####################################################################################
#                        FLIGHTSURF SETUP SCRIPT                                    #
#####################################################################################
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
#                                                                                   #
# Copyright (c) 2024 FlightSurf                                                     #
#                                                                                   #
# Permission is hereby granted, free of charge, to any person obtaining a copy      #
# of this software and associated documentation files (the "Software"), to deal     #
# in the Software without restriction, including without limitation the rights      #
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell         #
# copies of the Software, and to permit persons to whom the Software is             #
# furnished to do so, subject to the following conditions:                          #
#                                                                                   #
# The above copyright notice and this permission notice shall be included in all    #
# copies or substantial portions of the Software.                                   #
#                                                                                   #
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR        #
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,          #
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE       #
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER            #
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,     #
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE     #
# SOFTWARE.                                                                         #
#                                                                                   #
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

set -e
trap 'echo "------------"; echo "[ERROR] Error in line $LINENO when executing: $BASH_COMMAND"' ERR
renice 10 $$ &>/dev/null

if [[ $1 == reinstall ]]; then
    REINSTALL=yes
fi

if [ "$(id -u)" != "0" ]; then
    echo -e "\033[33m"
    echo "This script must be run using sudo or as root."
    echo -e "\033[37m"
    exit 1
fi

# The flightsurf-feeder package owns the feeder now: these scripts must not
# overwrite its files (see packaging/feeder/migrate.sh).
if dpkg-query -W -f='${Status}' flightsurf-feeder 2>/dev/null | grep -q 'ok installed' \
    || rpm -q flightsurf-feeder &>/dev/null; then
    echo "This feeder is managed by the flightsurf-feeder package. Use:"
    echo "  sudo apt update && sudo apt upgrade     (update; Fedora: sudo dnf upgrade)"
    echo "  sudo flightsurf-feeder setup            (settings)"
    echo "  sudo apt remove flightsurf-feeder       (remove; Fedora: sudo dnf remove)"
    exit 0
fi

function aptInstall() {
    if ! apt install -y --no-install-recommends --no-install-suggests "$@"; then
        apt update
        if ! apt install -y --no-install-recommends --no-install-suggests "$@"; then
            apt clean -y || true
            apt --fix-broken install -y || true
            apt install --no-install-recommends --no-install-suggests -y $packages
        fi
    fi
}


packages="git wget unzip curl build-essential pkg-config python3-dev socat python3-venv ncurses-dev ncurses-bin uuid-runtime zlib1g-dev zlib1g"
if ! grep -E 'wheezy|jessie' /etc/os-release -qs; then
    packages+=" libzstd-dev libzstd1"
fi

if command -v apt &>/dev/null; then
    aptInstall $packages
    if ! command -v nc &>/dev/null; then
        aptInstall netcat-openbsd || true
    fi
elif command -v yum &>/dev/null; then
    yum install -y git curl socat python3-virtualenv python3-devel gcc make pkgconf-pkg-config ncurses-devel nc uuid zlib-devel zlib libzstd-devel libzstd
elif command -v dnf &>/dev/null; then
    dnf install -y git curl socat python3-virtualenv python3-devel gcc make pkgconf-pkg-config ncurses-devel nc uuid zlib-devel zlib libzstd-devel libzstd
fi

hash -r

function getGIT() {
    # getGIT $REPO $BRANCH $TARGET (directory)
    if [[ -z "$1" ]] || [[ -z "$2" ]] || [[ -z "$3" ]]; then echo "getGIT wrong usage, check your script or tell the author!" 1>&2; return 1; fi
    REPO="$1"; BRANCH="$2"; TARGET="$3"; pushd .; tmp=/tmp/getGIT-tmp.$RANDOM.$RANDOM
    if cd "$TARGET" &>/dev/null && [[ $(git remote get-url origin) == "$REPO" ]] && git fetch --depth 1 origin "$BRANCH" && git reset --hard FETCH_HEAD; then popd && return 0; fi
    popd; if ! cd /tmp || ! rm -rf "$TARGET"; then return 1; fi
    if git clone --depth 1 --single-branch --branch "$2" "$1" "$3"; then return 0; fi
    if wget -O "$tmp" "${REPO%".git"}/archive/$BRANCH.zip" && unzip "$tmp" -d "$tmp.folder"; then
        if mv -fT "$tmp.folder/$(ls $tmp.folder)" "$TARGET"; then rm -rf "$tmp" "$tmp.folder"; return 0; fi
    fi
    rm -rf "$tmp" "$tmp.folder"; return 1
}
function getCommit() {
    # getCommit $REPO $COMMIT $TARGET (directory): the source tree at exactly that commit
    if [[ -z "$1" ]] || [[ -z "$2" ]] || [[ -z "$3" ]]; then echo "getCommit wrong usage, check your script or tell the author!" 1>&2; return 1; fi
    local repo="$1" commit="$2" target="$3" tmp=/tmp/getCommit-tmp.$RANDOM.$RANDOM
    if [[ $(git -C "$target" remote get-url origin 2>/dev/null) != "$repo" ]]; then
        rm -rf "$target"
        git init -q "$target" && git -C "$target" remote add origin "$repo" || true
    fi
    if git -C "$target" fetch --depth 1 origin "$commit" && git -C "$target" reset --hard "$commit"; then return 0; fi
    rm -rf "$target"
    if wget -O "$tmp" "${repo%".git"}/archive/$commit.zip" && unzip "$tmp" -d "$tmp.folder"; then
        if mv -fT "$tmp.folder/$(ls "$tmp.folder")" "$target"; then rm -rf "$tmp" "$tmp.folder"; return 0; fi
    fi
    rm -rf "$tmp" "$tmp.folder"; return 1
}

REPO="https://github.com/flightsurf/flightsurf-feeder.git"
BRANCH="main"

IPATH=/usr/local/share/flightsurf
GIT="$IPATH/git"
mkdir -p $IPATH

LOGFILE="$IPATH/lastlog"
rm -f $LOGFILE
touch $LOGFILE

if [[ "$1" == "test" ]]; then
    cp -T -a ./ /tmp/ax_test
    GIT=/tmp/ax_test
else
    getGIT "$REPO" "$BRANCH" "$GIT" >> $LOGFILE
fi
cd "$GIT"

if ! diff "$GIT/update.sh" "$IPATH/update.sh" &>/dev/null; then
    rm -f "$IPATH/update.sh"
    cp "$GIT/update.sh" "$IPATH/update.sh"
    bash "$IPATH/update.sh"
    exit $?
fi

# shellcheck source=scripts/flightsurf-lib.sh
source "$GIT/scripts/flightsurf-lib.sh"
# The readsb and mlat-client commits to build (READSB_/MLAT_ REPO and COMMIT),
# the same ones the Debian and RPM packages are built from.
# shellcheck source=packaging/pins.env
source "$GIT/packaging/pins.env"
CONFIG=/etc/default/flightsurf

function loadConfig() {
    # shellcheck source=/dev/null
    source "$CONFIG"
    if [[ -z $UUID_FILE ]]; then
        UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
    fi
}

fs_config_migrate "$CONFIG"
loadConfig
if [[ -z $INPUT ]] || [[ -z $INPUT_TYPE ]] || [[ -z $USER ]] \
    || [[ -z $LATITUDE ]] || [[ -z $LONGITUDE ]] || [[ -z $ALTITUDE ]] \
    || [[ -z $MLATSERVER ]] || [[ -z $UUID_FILE ]] || [[ -z $TARGET ]] || [[ -z $NET_OPTIONS ]] \
    || [[ -z $TERMS_ACCEPTED || $TERMS_ACCEPTED == 0 ]]; then
    # Ask for the missing settings (and the terms), then carry on with the update.
    rc=0
    bash "$GIT/setup.sh" --configure-only || rc=$?
    # 4: saved, but the user chose to start once the decoder runs.
    ((rc != 4)) || exit 0
    ((rc == 0)) || exit $rc
    fs_config_migrate "$CONFIG"
    unset MLAT_ENABLED TERMS_ACCEPTED
    loadConfig
fi

# Revised terms: ask now when someone is at the terminal. A feeder that
# accepted an older version keeps sending either way.
if ! fs_terms_check "${TERMS_ACCEPTED-}" || [[ $FS_TERMS_STATE == outdated ]]; then
    if [[ -t 0 && $FS_TERMS_STATE != missing ]]; then
        FLIGHTSURF_NO_APPLY=1 bash "$GIT/configure.sh" --terms-only || true
        unset TERMS_ACCEPTED
        loadConfig
        fs_terms_check "${TERMS_ACCEPTED-}" || true
    fi
    if [[ $FS_TERMS_STATE != accepted ]]; then
        echo "--------------------"
        fs_terms_message
        echo "--------------------"
    fi
fi

MLAT_PRESENT=0
[[ -z ${MLAT_ENABLED+x} ]] || MLAT_PRESENT=1
MLAT_STATE=$(fs_mlat_state "$MLAT_PRESENT" "${MLAT_ENABLED-}" "$USER" "$LATITUDE" "$LONGITUDE") || true
case $MLAT_STATE in
    enabled) MLAT_DISABLED=0 ;;
    disabled) MLAT_DISABLED=1 ;;
    invalid)
        MLAT_DISABLED=1
        echo "--------------------"
        echo "MLAT is off: MLAT_ENABLED in $CONFIG is \"$MLAT_ENABLED\"; it must be true or false."
        echo "--------------------"
        ;;
    *)
        MLAT_DISABLED=1
        echo "--------------------"
        echo "MLAT is off: the MLAT name and location in $CONFIG conflict."
        echo "Run the setup again to choose: sudo bash $IPATH/git/setup.sh"
        echo "--------------------"
        ;;
esac

# A unit that does not exist yet is a first install: only then does this
# script enable it. Existing services keep their enabled, disabled or masked state.
FEED_FIRST=no
MLAT_FIRST=no
[[ $(fs_unit_state flightsurf-feed) != not-found ]] || FEED_FIRST=yes
[[ $(fs_unit_state flightsurf-mlat) != not-found ]] || MLAT_FIRST=yes

cp "$GIT/uninstall.sh" "$IPATH"
cp "$GIT"/scripts/*.sh "$IPATH"

UNAME=flightsurf
if ! id -u "${UNAME}" &>/dev/null
then
    # 2nd syntax is for fedora / centos
    adduser --system --home "$IPATH" --no-create-home --quiet "$UNAME" || adduser --system --home-dir "$IPATH" --no-create-home "$UNAME"
fi

sleep 0.25

# BUILD AND CONFIGURE THE MLAT-CLIENT PACKAGE

# shellcheck disable=SC2034 # unused (legacy)
progress=4
echo "Checking and installing prerequesites ..."

# Check that the prerequisite packages needed to build and install mlat-client are installed.

# only install chrony if chrony and ntp aren't running
if ! systemctl status chrony &>/dev/null && ! systemctl status ntp &>/dev/null; then
    # shellcheck disable=SC2034 # unused (legacy): chrony is never installed
    required_packages="chrony "
fi


# Quiet: the final result shows the UUID and how to claim it.
bash "$IPATH/git/create-uuid.sh" --quiet

VENV=$IPATH/venv
if [[ -f /usr/local/share/flightsurf/venv/bin/python3.7 ]] && command -v python3.9 &>/dev/null;
then
    rm -rf "$VENV"
fi


if [[ $REINSTALL != yes ]] && grep -qsx "$MLAT_COMMIT" $IPATH/mlat_version \
    && grep -qs -e '#!' "$VENV/bin/mlat-client" && { systemctl is-active flightsurf-mlat &>/dev/null || [[ "${MLAT_DISABLED}" == "1" ]] \
        || [[ $MLAT_FIRST == no && $(fs_unit_state flightsurf-mlat) != enabled ]]; }
then
    echo
    echo "mlat-client already installed, commit:"
    cat $IPATH/mlat_version
    echo
else
    echo
    echo "Installing mlat-client to virtual environment"
    echo
    # Check if the mlat-client git repository already exists.

    MLAT_GIT="$IPATH/mlat-client-git"

    # getCommit $REPO $COMMIT $TARGET-DIR
    getCommit "$MLAT_REPO" "$MLAT_COMMIT" "$MLAT_GIT" &> $LOGFILE

    cd $MLAT_GIT

    rm -rf "$VENV-backup"
    mv "$VENV" "$VENV-backup" -f &>/dev/null || true
    if /usr/bin/python3 -m venv "$VENV" >> "$LOGFILE" 2>&1 \
        && "$VENV/bin/python3" -m pip install --use-pep517 --no-deps --no-cache-dir "$MLAT_GIT" >> "$LOGFILE" 2>&1 \
        && echo "$MLAT_COMMIT" > "$IPATH/mlat_version"; then
        rm -rf "$VENV-backup"
    else
        rm -f "$IPATH/mlat_version"
        rm -rf "$VENV"
        mv "$VENV-backup" "$VENV" &>/dev/null || true
        echo "--------------------"
        echo "Installing mlat-client failed, if there was an old version it has been restored."
        tail -n 30 "$LOGFILE"
        echo "Full build log: $LOGFILE"
        echo "The build needs access to pypi.org (pip downloads the Python build tools)."
        echo "Will continue installation to try and get at least the feed client working."
        echo "Please report this error to the FlightSurf forums or discord."
        echo "--------------------"
    fi
fi


# copy flightsurf-mlat service file
cp "$GIT"/scripts/flightsurf-mlat.service /lib/systemd/system


# SETUP FEEDER TO SEND DUMP1090 DATA TO FLIGHTSURF

READSB_GIT="$IPATH/readsb-git"
READSB_BIN="$IPATH/feed-flightsurf"
if [[ $REINSTALL != yes ]] && grep -qsx "$READSB_COMMIT" $IPATH/readsb_version \
    && "$READSB_BIN" -V && { systemctl is-active flightsurf-feed &>/dev/null \
        || [[ $FEED_FIRST == no && $(fs_unit_state flightsurf-feed) != enabled ]]; }
then
    echo
    echo "Feed client already installed, commit:"
    cat $IPATH/readsb_version
    echo
else
    echo
    echo "Compiling / installing the readsb based feed client"
    echo

    #compile readsb

    # getCommit $REPO $COMMIT $TARGET-DIR
    getCommit "$READSB_REPO" "$READSB_COMMIT" "$READSB_GIT" &> $LOGFILE

    cd "$READSB_GIT"
    
    echo "-----------------------------------------------" 
    echo "Compiling the code, could take a short while"
    echo "-----------------------------------------------"


    make clean
    make -j2 AIRCRAFT_HASH_BITS=12 >> $LOGFILE
    rm -f "$READSB_BIN"
    cp readsb "$READSB_BIN"
    echo "$READSB_COMMIT" > $IPATH/readsb_version

    echo
fi

#end compile readsb

cp "$GIT"/scripts/flightsurf-feed.service /lib/systemd/system


# Same rule as reconfiguring (fs_apply): masked and disabled services are left
# as they are; a service is only enabled on a first install, or flightsurf-mlat
# when MLAT_ENABLED was changed.
if ! fs_update_services "$FEED_FIRST" "$MLAT_FIRST" "$MLAT_STATE"; then
    for unit in flightsurf-feed flightsurf-mlat; do
        if [[ $(fs_unit_state "$unit") == enabled ]] && ! systemctl is-active --quiet "$unit"; then
            [[ $unit == flightsurf-feed ]] && rm -f $IPATH/readsb_version
            [[ $unit == flightsurf-mlat ]] && rm -f $IPATH/mlat_version
            echo "---------------------------------"
            journalctl -u "$unit" | tail -n10
            echo "---------------------------------"
            echo "$unit service couldn't be started, please report this error to the FlightSurf forum or discord."
            echo "Try an copy as much of the output above and include it in your report, thank you!"
        fi
    done
    echo "---------------------------------"
    FS_STATUS_PRESENTATION=setup fs_status_report || true
    exit 1
fi


# Remove old method of starting the feed scripts if present from rc.local
# Kill the old FlightSurf scripts in case they are still running from a previous install including spawned programs
for name in flightsurf-netcat_maint.sh flightsurf-socat_maint.sh flightsurf-mlat_maint.sh; do
    if grep -qs -e "$name" /etc/rc.local; then
        sed -i -e "/$name/d" /etc/rc.local || true
    fi
    if PID="$(pgrep -f "$name" 2>/dev/null)" && PIDS="$PID $(pgrep -P $PID 2>/dev/null)"; then
        echo killing: $PIDS >> $LOGFILE 2>&1 || true
        kill -9 $PIDS >> $LOGFILE 2>&1 || true
    fi
done

# in case the mlat-client service using /etc/default/mlat-client as config is using FlightSurf as a host, disable the service
if grep -qs 'SERVER_HOSTPORT.*feed.flightsurf.io' /etc/default/mlat-client &>/dev/null; then
    systemctl disable --now mlat-client >> $LOGFILE 2>&1 || true
fi

# The final result stays visible after the interactive dialog is dismissed.
FS_STATUS_PRESENTATION=setup fs_status_report || true
