#!/bin/bash
# Adds a second MLAT client, flightsurf-mlat2, for another server port:
#   second-mlat.sh PORT [RESULTS]
# It runs the flightsurf-mlat.sh wrapper, so it uses the same config and the
# same MLAT rule: it idles while MLAT is off (MLAT_ENABLED="false").
SERVICE="${FS_SYSTEMD_DIR:-/lib/systemd/system}/flightsurf-mlat2.service"
IPATH=${FS_IPATH:-/usr/local/share/flightsurf}

if [[ -z ${1} ]]; then
    echo --------------
    echo ERROR: requires a parameter
    exit 1
fi
if ! [[ ${1} =~ ^[0-9]{1,5}$ ]]; then
    echo --------------
    echo "ERROR: the first parameter must be a port number"
    exit 1
fi
if [[ ${2-} == *[\"\\]* ]]; then
    echo --------------
    echo "ERROR: the results parameter must not contain quotes or backslashes"
    exit 1
fi

RESULTS_LINE=""
if [[ -n ${2-} ]]; then
    # systemd expands %, so double it.
    RESULTS_LINE="Environment=\"FS_MLAT_RESULTS=${2//%/%%}\""
fi

cat >"$SERVICE" <<EOF
[Unit]
Description=flightsurf-mlat2
Wants=network.target
After=network.target

[Service]
User=flightsurf
Environment="FS_MLAT_INSTANCE=2"
Environment="FS_MLAT_SERVER=feed.flightsurf.io:${1}"
${RESULTS_LINE}
ExecStart=$IPATH/flightsurf-mlat.sh
Type=simple
Restart=always
RestartSec=30
StartLimitInterval=1
StartLimitBurst=100
SyslogIdentifier=flightsurf-mlat2
Nice=-1

[Install]
WantedBy=default.target
EOF

systemctl daemon-reload
systemctl enable flightsurf-mlat2
systemctl restart flightsurf-mlat2

# Same rule as flightsurf-mlat; the wrapper checks it again at every start.
# shellcheck source=scripts/flightsurf-lib.sh
if source "$IPATH/flightsurf-lib.sh" 2>/dev/null && fs_config_load "$FLIGHTSURF_CONFIG"; then
    STATE=$(fs_mlat_state "$CFG_HAS_MLAT_ENABLED" "${CFG_MLAT_ENABLED-}" "${CFG_USER-}" \
        "${CFG_LATITUDE-}" "${CFG_LONGITUDE-}") || true
    if [[ $STATE != enabled ]]; then
        echo "MLAT is off in $FLIGHTSURF_CONFIG ($STATE): flightsurf-mlat2 idles until MLAT is switched on."
    fi
fi
