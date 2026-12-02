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

# First install: asks for the settings, saves them and runs update.sh to build
# and start the feed client. Installed feeder: asks for the settings, saves them
# and restarts the services, without updating or rebuilding anything.
# --configure-only: only ask and save (used by update.sh).

set -e

IPATH=/usr/local/share/flightsurf
GIT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=scripts/flightsurf-lib.sh
source "$GIT_DIR/scripts/flightsurf-lib.sh"

## we need to install stuff that require root, check for that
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

function installWhiptail() {
    if command -v whiptail &>/dev/null; then
        return 0
    fi

    echo "Installing whiptail for the setup dialogs ..."
    if command -v apt-get &>/dev/null; then
        apt-get update
        apt-get install -y --no-install-recommends --no-install-suggests whiptail
    elif command -v dnf &>/dev/null; then
        dnf install -y newt
    elif command -v yum &>/dev/null; then
        yum install -y newt
    else
        echo "whiptail is required for setup, but no supported package manager was found."
        exit 1
    fi
}

installWhiptail

if [[ $1 == --configure-only ]]; then
    rc=0
    FLIGHTSURF_NO_APPLY=1 bash "$GIT_DIR/configure.sh" || rc=$?
    exit $rc
fi

if fs_is_installed; then
    # Reconfigure: configure.sh saves and restarts the services itself.
    bash "$GIT_DIR/configure.sh"
    exit 0
fi

rc=0
bash "$GIT_DIR/configure.sh" || rc=$?
# 4: saved, but the user chose to start once the decoder runs.
((rc == 0)) || exit $rc
bash "$IPATH/git/update.sh"

exit 0
