#!/bin/bash
# Starts the FlightSurf feed client (readsb) with the settings from the config.
# It only transmits once FlightSurf feeder terms are accepted (any version; a
# newer version is asked for by setup and update.sh, see fs_terms_check).

# Logs why nothing is sent and idles; systemd starts the wrapper again after
# an hour, so it checks again. Setup restarts it once the terms are accepted.
function feedOff() {
    echo "$1"
    sleep 3600
    exit
}

LIB="$(dirname "$(readlink -f "$0")")/flightsurf-lib.sh"
# shellcheck source=scripts/flightsurf-lib.sh
source "$LIB" || feedOff "NOT TRANSMITTING: missing $LIB, run the update script"
# shellcheck source=/dev/null # the config file
source "$FLIGHTSURF_CONFIG"

fs_terms_check "${TERMS_ACCEPTED-}" || feedOff "$(fs_terms_message)"
[[ $FS_TERMS_STATE != outdated ]] || fs_terms_message

if ! [[ -d /run/flightsurf-feed/ ]]; then
    mkdir -p /run/flightsurf-feed
fi

if [[ -z $INPUT ]]; then
    INPUT="127.0.0.1:30005"
fi

INPUT_IP=$(echo "$INPUT" | cut -d: -f1)
INPUT_PORT=$(echo "$INPUT" | cut -d: -f2)
SOURCE="--net-connector $INPUT_IP,$INPUT_PORT,beast_in,silent_fail"

if [[ -z $UAT_INPUT ]]; then
    UAT_INPUT="127.0.0.1:30978"
fi

UAT_IP=$(echo "$UAT_INPUT" | cut -d: -f1)
UAT_PORT=$(echo "$UAT_INPUT" | cut -d: -f2)
UAT_SOURCE="--net-connector $UAT_IP,$UAT_PORT,uat_in,silent_fail"

# The option variables hold several words each, so they are not quoted. They
# come from the config (SC2153).
# shellcheck disable=SC2086,SC2153
exec "$FS_FEED_BIN" --net --net-only --quiet \
    --write-json /run/flightsurf-feed \
    --net-beast-reduce-interval $REDUCE_INTERVAL \
    $TARGET $NET_OPTIONS \
    --lat "$LATITUDE" --lon "$LONGITUDE" \
    $UUID_FILE $JSON_OPTIONS \
    $UAT_SOURCE \
    $SOURCE
