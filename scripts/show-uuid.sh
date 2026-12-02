#!/bin/bash
# Prints this feeder's UUID and where to claim it, so its owner can see its
# stats under My feeders on flightsurf.io.

# UUID_FILE from the config (through the shared helpers), else the default.
UUID_FILE="${FS_IPATH:-/usr/local/share/flightsurf}/flightsurf-uuid"
LIB="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/flightsurf-lib.sh"
HAVE_LIB=no
# shellcheck source=scripts/flightsurf-lib.sh
if [[ -f $LIB ]] && source "$LIB"; then
    UUID_FILE=$(fs_uuid_path)
    HAVE_LIB=yes
fi

if ! [ -f "$UUID_FILE" ]; then
    echo "No UUID file at $UUID_FILE. Run the FlightSurf update script first."
    exit 1
fi

UUID=$(tr -d '{}[:space:]' < "$UUID_FILE")
if [[ $HAVE_LIB == yes ]]; then
    fs_style 1
    fs_ui_uuid_box "$UUID"
    echo
    fs_ui_claim
    exit 0
fi
echo "Your FlightSurf feeder UUID: $UUID"
echo "To see this feeder's stats, sign in at https://flightsurf.io/feeders"
echo "and claim it with this UUID. Keep it private: whoever claims it first owns it."
