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

# Asks for the feeder settings, prefilled from the existing configuration, and
# saves them only after the final confirmation. Settings it does not ask about
# are kept as they are. On an installed feeder it then restarts the services
# (it never runs update.sh or rebuilds anything).
#
# Exit codes: 0 saved (and activated, if installed) or nothing to change,
# 1 canceled, 2 not saved, 3 saved but not activated, 4 saved without starting
# (the decoder was not available and the user chose to start later).
# FLIGHTSURF_NO_APPLY=1 saves without restarting services (used by update.sh).
# --terms-only: only show the terms and save their acceptance (used by
# update.sh when a new version requires newer terms).

set -e
trap 'echo "[ERROR] Error in line $LINENO when executing: $BASH_COMMAND"' ERR
renice 10 $$ &>/dev/null || true

GIT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=scripts/flightsurf-lib.sh
source "$GIT_DIR/scripts/flightsurf-lib.sh"

CONFIG=$FLIGHTSURF_CONFIG
WORK_FILES=()
trap 'rm -f -- "${WORK_FILES[@]}"' EXIT

function abort() {
    echo ------------
    echo "Setup canceled. Nothing was changed."
    echo "Please re-run this setup if this wasn't your intention."
    echo ------------
    exit 1
}

function declined() {
    echo ------------
    echo "Setup stopped: the FlightSurf feeder terms were not accepted. Nothing was changed."
    echo "Re-run this setup to read them again."
    echo ------------
    exit 1
}

# Raise FS_TERMS_VERSION in scripts/flightsurf-lib.sh with every change to
# TERMS.md; feeders then accept the new version.
TERMS_VERSION=$FS_TERMS_VERSION
TERMS_ONLY=no
[[ ${1-} != --terms-only ]] || TERMS_ONLY=yes

## CURRENT SETTINGS

if ! fs_config_load "$CONFIG"; then
    echo "Could not read $CONFIG. Nothing was changed."
    exit 2
fi
# No saved MLAT settings is a fresh setup, not a conflicting legacy config.
if [[ $CFG_HAS_MLAT_ENABLED == 0 && $CFG_HAS_USER == 0 \
    && $CFG_HAS_LATITUDE == 0 && $CFG_HAS_LONGITUDE == 0 ]]; then
    OLD_MLAT=disabled
    FRESH=yes
else
    OLD_MLAT=$(fs_mlat_state "$CFG_HAS_MLAT_ENABLED" "${CFG_MLAT_ENABLED-}" "${CFG_USER-}" \
        "${CFG_LATITUDE-}" "${CFG_LONGITUDE-}") || true
fi

# save_and_apply: saves CHANGES (KEY VALUE ...) over the config, then restarts
# the services for OLD_MLAT -> NEW_MLAT. Exits with the codes listed above.
save_and_apply() {
    ## SAVE

    BASE=$(mktemp)
    NEW_FILE=$(mktemp)
    WORK_FILES+=("$BASE" "$NEW_FILE")
    if [[ -e $CONFIG ]]; then
        cat -- "$CONFIG" >"$BASE"
    else
        cat >"$BASE" <<EOF
INPUT="127.0.0.1:30005"
REDUCE_INTERVAL="0.5"

# feed name for checking MLAT sync
# also displayed on the MLAT map
USER="0"

# true or false: whether this feeder takes part in MLAT
MLAT_ENABLED="false"

LATITUDE="0"
LONGITUDE="0"

ALTITUDE="0"

# this is the source for 978 data, use port 30978 from dump978 --raw-port
# if you're not receiving 978, don't worry about it, not doing any harm!
UAT_INPUT="127.0.0.1:30978"

RESULTS="--results beast,connect,127.0.0.1:30104"
RESULTS2="--results basestation,listen,31009"
RESULTS3="--results beast,listen,30157"
RESULTS4="--results beast,connect,127.0.0.1:36634"
# add --privacy between the quotes below to disable having the feed name shown on the mlat map
# (position is never shown accurately no matter the settings)
PRIVACY=""
INPUT_TYPE="dump1090"

# the version of TERMS.md accepted during setup
TERMS_ACCEPTED="0"

MLATSERVER="feed.flightsurf.io:36090"
UUID_FILE="--uuid-file $FS_UUID_DEFAULT"
TARGET="--net-connector feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005"
NET_OPTIONS="--net-heartbeat 60 --net-ro-size 1280 --net-ro-interval 0.2 --net-ro-port 0 --net-sbs-port 0 --net-bi-port 36634 --net-bo-port 0 --net-ri-port 0 --write-json-every 1"
JSON_OPTIONS="--max-range 450 --json-location-accuracy 2 --range-outline-hours 24"
EOF
    fi

    if ! fs_config_merge "$BASE" "$NEW_FILE" "${CHANGES[@]}" || ! fs_config_save "$CONFIG" "$NEW_FILE"; then
        echo ------------
        echo "NOT SAVED: could not write $CONFIG."
        echo "The previous configuration is unchanged and no service was restarted."
        echo ------------
        exit 2
    fi

    echo ------------
    if [[ -n $FS_LAST_BACKUP ]]; then
        echo "Saved: $CONFIG (previous version backed up to $FS_LAST_BACKUP)"
    else
        echo "Saved: $CONFIG"
    fi

    ## ACTIVATE

    if [[ ${START-yes} == no ]]; then
        echo "Not started: the decoder was not available, so no service was restarted."
        echo "Once it runs, start the feeder with:"
        if [[ -n ${FS_PACKAGED-} && ${FLIGHTSURF_NO_APPLY-} == 1 ]]; then
            echo "  sudo $FS_SETUP_COMMAND"
        elif fs_is_installed; then
            echo "  sudo systemctl restart $FS_FEED_SERVICE $FS_MLAT_SERVICE"
        else
            echo "  sudo bash $FS_IPATH/git/update.sh"
        fi
        echo ------------
        exit 4
    fi

    if [[ ${FLIGHTSURF_NO_APPLY-} == 1 ]] || ! fs_is_installed; then
        echo "Not activated yet: the feed client is installed and started next."
        echo ------------
        exit 0
    fi

    if fs_apply "$OLD_MLAT" "$NEW_MLAT"; then
        echo "Activated: running services now use the new settings."
        echo ------------
        fs_status_report || true
        echo ------------
        exit 0
    fi

    echo ------------
    echo "NOT ACTIVATED: the new settings are saved, but not every service is running."
    if [[ -n $FS_LAST_BACKUP ]]; then
        echo "To go back to the previous settings, run:"
        echo "  sudo cp -p '$FS_LAST_BACKUP' '$(readlink -f -- "$CONFIG")' && sudo systemctl restart $FS_FEED_SERVICE $FS_MLAT_SERVICE"
    fi
    echo ------------
    exit 3
}

## WHIPTAIL DIALOGS

BACKTITLETEXT="FlightSurf Setup Script"

# Dialog size: 78 columns where the terminal allows, smaller on narrow or short
# terminals (whiptail fails on a dialog larger than the screen).
TERM_COLS=$(tput cols 2>/dev/null) || TERM_COLS=80
TERM_ROWS=$(tput lines 2>/dev/null) || TERM_ROWS=24
[[ $TERM_COLS =~ ^[0-9]+$ ]] || TERM_COLS=80
[[ $TERM_ROWS =~ ^[0-9]+$ ]] || TERM_ROWS=24
W=$((TERM_COLS - 2 < 78 ? TERM_COLS - 2 : 78))
((W >= 40)) || W=40
# h HEIGHT: HEIGHT, or less if the terminal is shorter.
function h() {
    local max=$((TERM_ROWS - 2 > 8 ? TERM_ROWS - 2 : 8))
    echo $(($1 < max ? $1 : max))
}

# yesno TITLE TEXT HEIGHT [whiptail options]: returns 0 for yes, 1 for no; Esc aborts.
function yesno() {
    local title=$1 text=$2 height=$3 rc=0
    shift 3
    whiptail --backtitle "$BACKTITLETEXT" --title "$title" "$@" --yesno "$text" "$(h "$height")" "$W" || rc=$?
    case $rc in
        0) return 0 ;;
        1) return 1 ;;
        *) abort ;;
    esac
}

# inputbox TITLE TEXT HEIGHT INITIAL: prints the answer; Esc aborts.
function inputbox() {
    whiptail --backtitle "$BACKTITLETEXT" --title "$1" --nocancel --inputbox "$2" "$(h "$3")" "$W" "$4" 3>&1 1>&2 2>&3 || abort
}

TERMS_NOTE=""
fs_terms_check "${CFG_TERMS_ACCEPTED-}" || true
case $FS_TERMS_STATE in
    outdated) TERMS_NOTE="The terms have changed since you last accepted them." ;;
esac

if [[ $FS_TERMS_STATE != accepted ]]; then
    TERMS_TEXT=$(bash "$GIT_DIR/scripts/render-terms.sh" "$GIT_DIR/TERMS.md") || abort
    TERMS_INTRO="Share your receiver's aircraft data with FlightSurf. Setup will ask for your receiver settings next."
    [[ $TERMS_ONLY != yes ]] || TERMS_INTRO="Review and accept the updated FlightSurf feeder terms."
    [[ -z $TERMS_NOTE ]] || TERMS_INTRO+=$'\n\n'"$TERMS_NOTE"
    TERMS_PROMPT="$TERMS_INTRO

FlightSurf feeder terms, also at:
$FS_TERMS_URL

KEYBOARD CONTROLS
Accept is selected. Enter accepts.
To scroll: press Tab once, then Up/Down or Page Up/Page Down.
To choose: Tab to highlight Accept or Decline, then Enter.

$TERMS_TEXT"
    # whiptail focuses the text in a scrollable yes/no box unless --defaultno
    # is set. Put Accept on that explicitly focused button (exit status 1).
    terms_rc=0
    whiptail --backtitle "$BACKTITLETEXT" --title "FlightSurf setup and terms" \
        --scrolltext --yes-button "Decline" --no-button "Accept" --defaultno \
        --yesno "$TERMS_PROMPT" "$(h 22)" "$W" || terms_rc=$?
    case $terms_rc in
        1) ;; # Accept
        0) declined ;;
        *) abort ;;
    esac
fi

if [[ $TERMS_ONLY == yes ]]; then
    if [[ $FS_TERMS_STATE == accepted ]]; then
        echo "FlightSurf feeder terms are already accepted. Nothing was changed."
        exit 0
    fi
    if [[ ! -e $CONFIG ]]; then
        echo "No configuration at $CONFIG: run the full setup instead. Nothing was changed."
        exit 2
    fi
    CHANGES=(TERMS_ACCEPTED "$TERMS_VERSION")
    NEW_MLAT=$OLD_MLAT
    save_and_apply
fi

## MLAT

case $OLD_MLAT in
    inconsistent)
        whiptail --backtitle "$BACKTITLETEXT" --title "MLAT settings need your answer" --msgbox \
            "Your current settings conflict, so MLAT is off until you choose:\n\nMLAT name (USER): \"${CFG_USER-}\"\nLatitude: \"${CFG_LATITUDE-}\"\nLongitude: \"${CFG_LONGITUDE-}\"\n\nOlder setups turned MLAT off with a name or coordinate of 0." \
            "$(h 15)" "$W" || abort
        ;;
    invalid)
        whiptail --backtitle "$BACKTITLETEXT" --title "MLAT settings need your answer" --msgbox \
            "MLAT_ENABLED is \"${CFG_MLAT_ENABLED-}\", which is not valid (true or false), so MLAT is off until you choose." \
            "$(h 10)" "$W" || abort
        ;;
esac

# Yes on a fresh setup or when MLAT is on; No when it was turned off or the
# saved settings need an answer.
MLAT_DEFAULT=()
[[ $OLD_MLAT == enabled || ${FRESH-} == yes ]] || MLAT_DEFAULT=(--defaultno)
if yesno "MLAT" "Enable MLAT?\n\nMLAT locates aircraft without ADS-B by comparing signals from several receivers. It needs the precise location of your antenna, and shows a name for your feeder on the MLAT map (the pin is offset for privacy)." \
    13 "${MLAT_DEFAULT[@]}"; then
    NEW_MLAT=enabled
else
    NEW_MLAT=disabled
fi

if [[ $NEW_MLAT == enabled ]]; then
    NAME_INIT=${CFG_USER-}
    [[ $NAME_INIT != 0 && $NAME_INIT != disable ]] || NAME_INIT=""
    NAME_TITLE="Feeder MLAT Name"
    while true; do
        ANSWER=$(inputbox "$NAME_TITLE" "\nPlease enter a unique name to be shown on the MLAT map (the pin will be offset for privacy)\n\nExample: \"william34-london\", \"william34-jersey\", etc." 12 "$NAME_INIT")
        NEW_USER=$(fs_sanitize_name "$ANSWER")
        NAME_INIT=$ANSWER
        if [[ -z $NEW_USER || $NEW_USER == 0 || $NEW_USER == disable ]]; then
            NAME_TITLE="Feeder MLAT Name (please enter a name)"
        elif ((${#NEW_USER} > FS_NAME_MAX)); then
            NAME_TITLE="Feeder MLAT Name (too long: at most $FS_NAME_MAX characters)"
        else
            break
        fi
    done
    whiptail --backtitle "$BACKTITLETEXT" --title "$BACKTITLETEXT" \
        --msgbox "For MLAT the precise location of your antenna is required.\
        \n\nA small error of 15 m / 45 ft will cause issues with MLAT!\
        \n\nTo get your location, use any online map service or this website: https://www.mapcoordinates.net/en" "$(h 12)" "$W" || abort
else
    # Keep the name, so turning MLAT on again later keeps it too.
    NEW_USER=${CFG_USER:-0}
    whiptail --backtitle "$BACKTITLETEXT" --title "$BACKTITLETEXT" \
        --msgbox "MLAT is off.\
        \n\nSetup still asks for your receiver's location: an approximate one is enough. It is used only on this receiver (for example for the range of the local map) and is not sent to the server." "$(h 12)" "$W" || abort
fi

## LOCATION

# MLAT needs the antenna's precise location; without it an approximate one does.
if [[ $NEW_MLAT == enabled ]]; then
    LAT_TEXT="precise latitude in degrees with 5 decimal places"
    LON_TEXT="precise longitude in degrees with 5 decimal places"
else
    LAT_TEXT="approximate latitude in degrees"
    LON_TEXT="approximate longitude in degrees"
fi

NEW_LATITUDE=${CFG_LATITUDE-}
TITLE="Receiver Latitude"
while true; do
    NEW_LATITUDE=$(inputbox "$TITLE" "\nEnter your receiver's $LAT_TEXT, from -90 to 90.\n(Example: 32.36291)" 12 "$NEW_LATITUDE")
    fs_valid_lat "$NEW_LATITUDE" && break
    TITLE="Receiver Latitude (not valid: $NEW_LATITUDE; use a dot for decimals)"
done

NEW_LONGITUDE=${CFG_LONGITUDE-}
TITLE="Receiver Longitude"
while true; do
    NEW_LONGITUDE=$(inputbox "$TITLE" "\nEnter your receiver's $LON_TEXT, from -180 to 180.\n(Example: -64.71492)" 12 "$NEW_LONGITUDE")
    fs_valid_lon "$NEW_LONGITUDE" && break
    TITLE="Receiver Longitude (not valid: $NEW_LONGITUDE; use a dot for decimals)"
done

if [[ $NEW_MLAT == enabled ]]; then
    ALT_INIT=""
    if [[ ${CFG_ALTITUDE-} != 0 ]] && fs_valid_alt_stored "${CFG_ALTITUDE-}"; then
        ALT_INIT=$(fs_alt_for_display "$CFG_ALTITUDE")
    fi
    TITLE="Altitude above sea level (at the antenna):"
    while true; do
        ALT_INIT=$(inputbox "$TITLE" \
"\nEnter the altitude of your antenna above sea level, with its unit:\n\n\
in feet like this:                   255ft\n\
or in meters like this:               78m\n" 12 "$ALT_INIT")
        fs_valid_alt_input "$ALT_INIT" && break
        TITLE="Altitude (not valid: $ALT_INIT)"
    done
    NEW_ALTITUDE=$(fs_normalize_alt "$ALT_INIT")
else
    NEW_ALTITUDE=${CFG_ALTITUDE:-0}
fi

## DATA SOURCE (kept if already set)

NEW_INPUT=${CFG_INPUT-}
NEW_INPUT_TYPE=${CFG_INPUT_TYPE-}
if [[ -z $NEW_INPUT || -z $NEW_INPUT_TYPE ]]; then
    DETECTED_INPUT="127.0.0.1:30005"
    DETECTED_TYPE="dump1090"
    if [[ $(hostname) == "radarcape" ]] || pgrep rcd &>/dev/null; then
        DETECTED_INPUT="127.0.0.1:10003"
        DETECTED_TYPE="radarcape_gps"
    fi
    NEW_INPUT=${NEW_INPUT:-$DETECTED_INPUT}
    NEW_INPUT_TYPE=${NEW_INPUT_TYPE:-$DETECTED_TYPE}
fi

## DECODER CHECK

# Is the decoder there? If not: Retry, Edit source, or Save without starting.
START=yes
if [[ ${FLIGHTSURF_SKIP_DECODER_CHECK-} != 1 ]]; then
    while ! fs_decoder_reachable "$NEW_INPUT"; do
        CHOICE=$(whiptail --backtitle "$BACKTITLETEXT" --title "Decoder not available" --nocancel --menu \
            "No ADS-B decoder answers at $NEW_INPUT (Beast output).\n\nStart your decoder (readsb, dump1090, ...) and choose Retry, or enter where it runs." \
            "$(h 16)" "$W" 3 retry "Retry" edit "Edit source (host:port)" save "Save without starting" 3>&1 1>&2 2>&3) || abort
        case $CHOICE in
            edit)
                TITLE="Data source"
                while true; do
                    NEW_INPUT=$(inputbox "$TITLE" "\nEnter the host and Beast output port of your decoder.\n(Example: 127.0.0.1:30005 or 192.168.1.20:30005)" 12 "$NEW_INPUT")
                    [[ $NEW_INPUT =~ ^[A-Za-z0-9._-]+:[0-9]{1,5}$ ]] && break
                    TITLE="Data source (not valid: $NEW_INPUT; use host:port)"
                done
                # INPUT_TYPE (the timestamp format) is kept: the port alone
                # does not tell it (custom ports, forwarded connections).
                ;;
            save)
                START=no
                break
                ;;
        esac
    done
fi

## STAGE THE CHANGES

if [[ $NEW_MLAT == enabled ]]; then NEW_FLAG=true; else NEW_FLAG=false; fi

CHANGES=()
# stage KEY VALUE: only keys that are missing or differ from the saved value.
function stage() {
    local has="CFG_HAS_$1" cur="CFG_$1"
    if [[ ${!has} != 1 || ${!cur-} != "$2" ]]; then
        CHANGES+=("$1" "$2")
    fi
}
stage USER "$NEW_USER"
stage LATITUDE "$NEW_LATITUDE"
stage LONGITUDE "$NEW_LONGITUDE"
stage ALTITUDE "$NEW_ALTITUDE"
stage INPUT "$NEW_INPUT"
stage INPUT_TYPE "$NEW_INPUT_TYPE"
stage MLAT_ENABLED "$NEW_FLAG"
[[ $FS_TERMS_STATE == accepted ]] || stage TERMS_ACCEPTED "$TERMS_VERSION"

if [[ $NEW_MLAT == enabled ]]; then
    SUMMARY="MLAT: on\nMLAT name: $NEW_USER\nAltitude: $(fs_alt_for_display "$NEW_ALTITUDE")\n"
else
    SUMMARY="MLAT: off\n"
fi
SUMMARY+="Latitude: $NEW_LATITUDE\nLongitude: $NEW_LONGITUDE\nData source: $NEW_INPUT ($NEW_INPUT_TYPE)"

if ((${#CHANGES[@]} == 0)); then
    whiptail --backtitle "$BACKTITLETEXT" --title "No changes" --msgbox "$SUMMARY\n\nNothing changed, so nothing was saved." "$(h 14)" "$W" || true
    echo "No changes: $CONFIG was left as it is."
    exit 0
fi

yesno "Save these settings?" "$SUMMARY\n\nOther settings in $CONFIG are kept.\n\nSave these settings?" 16 \
    --yes-button "Save" --no-button "Cancel" || abort

save_and_apply
