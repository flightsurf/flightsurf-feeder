#!/bin/bash
# Shows what this machine can see about the feeder, reported separately:
# service running, receiver data detected (the message count rises), the feed
# client connected to the FlightSurf server, and receipt (unconfirmed here:
# check the feeder page on flightsurf.io).
#   status.sh [WINDOW_SECONDS]   (default 30)
LIB="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/flightsurf-lib.sh"
# shellcheck source=scripts/flightsurf-lib.sh
source "$LIB" || exit 2
if [[ -n ${1-} ]]; then
    [[ $1 =~ ^[0-9]+$ ]] || { echo "usage: $0 [WINDOW_SECONDS]" >&2; exit 2; }
    FLIGHTSURF_STATUS_WINDOW=$1
fi
fs_status_report
