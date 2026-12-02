#!/bin/bash

function mlatOff() {
    echo "MLAT DISABLED${1:+: $1}"
    sleep 3600
    exit
}

# The MLAT and terms rules shared with setup and update.sh.
LIB="$(dirname "$(readlink -f "$0")")/flightsurf-lib.sh"
# shellcheck source=scripts/flightsurf-lib.sh
source "$LIB" || mlatOff "missing $LIB, run the update script"
# shellcheck source=/dev/null # the config file
source "$FLIGHTSURF_CONFIG"

# A second MLAT client (scripts/second-mlat.sh) runs this same wrapper, so it
# follows the same MLAT rule. Its unit sets FS_MLAT_INSTANCE=2, the server in
# FS_MLAT_SERVER and optionally its own results in FS_MLAT_RESULTS; it only
# uses one results option, so the listen ports of the first client stay free.
if [[ ${FS_MLAT_INSTANCE-} == 2 ]]; then
    MLATSERVER=$FS_MLAT_SERVER
    RESULTS=${FS_MLAT_RESULTS-$RESULTS}
    RESULTS1="" RESULTS2="" RESULTS3="" RESULTS4=""
fi

# Same terms rule as the feed: no MLAT data without accepted terms.
fs_terms_check "${TERMS_ACCEPTED-}" || mlatOff "$(fs_terms_message)"
[[ $FS_TERMS_STATE != outdated ]] || fs_terms_message

MLAT_PRESENT=0
[[ -z ${MLAT_ENABLED+x} ]] || MLAT_PRESENT=1
MLAT_STATE=$(fs_mlat_state "$MLAT_PRESENT" "$MLAT_ENABLED" "$USER" "$LATITUDE" "$LONGITUDE")
case $MLAT_STATE in
    enabled) ;;
    invalid) mlatOff "configuration error: MLAT_ENABLED is \"$MLAT_ENABLED\", it must be true or false" ;;
    inconsistent) mlatOff "the MLAT name and location settings conflict, run the setup again to choose" ;;
    *) mlatOff ;;
esac

# The package splits the MLAT client off (flightsurf-mlat-client).
[[ -x $FS_MLAT_BIN ]] || mlatOff "the MLAT client is not installed ($FS_MLAT_BIN)${FS_MLAT_INSTALL_HINT:+; $FS_MLAT_INSTALL_HINT}"

INPUT_IP=$(echo "$INPUT" | cut -d: -f1)
INPUT_PORT=$(echo "$INPUT" | cut -d: -f2)

sleep 2

while ! nc -z "$INPUT_IP" "$INPUT_PORT" && command -v nc &>/dev/null; do
    echo "Could not connect to $INPUT_IP:$INPUT_PORT, retry in 10 seconds."
    sleep 10
done

# The option variables hold several words each, so they are not quoted.
# shellcheck disable=SC2086
exec "$FS_MLAT_BIN" \
    --input-type "$INPUT_TYPE" --no-udp \
    --input-connect "$INPUT" \
    --server "$MLATSERVER" \
    --user "$USER" \
    --lat "$LATITUDE" \
    --lon "$LONGITUDE" \
    --alt "$ALTITUDE" \
    $PRIVACY \
    $UUID_FILE \
    $RESULTS $RESULTS1 $RESULTS2 $RESULTS3 $RESULTS4
