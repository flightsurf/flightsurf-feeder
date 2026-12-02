#!/usr/bin/env bats
# The status report (service, receiver data, server connection, receipt) read
# from what the feed client writes, and the setup choices when the decoder is
# not available. The feed client stub writes stats.json and stats.prom the
# way readsb does.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

IPATH=/usr/local/share/flightsurf
CONFIG=/etc/default/flightsurf
FEED=flightsurf-feed
MLAT=flightsurf-mlat

config() {
    cat <<EOF
INPUT="${1:-127.0.0.1:30005}"
INPUT_TYPE="dump1090"
USER="tester"
MLAT_ENABLED="false"
LATITUDE="51.5"
LONGITUDE="-0.1"
ALTITUDE="100m"
MLATSERVER="feed.flightsurf.io:36090"
UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
TARGET="--net-connector feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005"
NET_OPTIONS="--net-heartbeat 60"
REDUCE_INTERVAL="0.5"
TERMS_ACCEPTED="1"
EOF
}

# stub_feed STEP CONNECTED: a feed client that writes statistics every second;
# the message count grows by STEP, the server connection is CONNECTED seconds
# old (0: not connected). The input connector is always reported connected.
stub_feed() {
    cat >"$IPATH/feed-flightsurf" <<EOF
#!/bin/bash
while [[ \$1 != --write-json ]]; do shift; done
dir=\$2 n=100 up=$2
while :; do
    printf '{"now":1,"last1min":{"messages_valid": 5},"total":{"messages_valid": %d}}\n' \$n >"\$dir/stats.json"
    printf 'readsb_net_connector_status{host="127.0.0.1",port="30005"} 50\nreadsb_net_connector_status{host="feed.flightsurf.io",port="36004"} %d\n' \$up >"\$dir/stats.prom"
    n=\$((n + $1))
    [[ \$up == 0 ]] || up=\$((up + 1))
    sleep 1
done
EOF
    chmod 0755 "$IPATH/feed-flightsurf"
}

setup() {
    export FLIGHTSURF_ACTIVATE_WAIT=2 FLIGHTSURF_STATUS_WINDOW=2 FLIGHTSURF_STATUS_FIRST_WAIT=5
    export FLIGHTSURF_STATUS_CONNECT_WAIT=2
    export WHIPTAIL_ANSWERS="$BATS_TEST_TMPDIR/answers" WHIPTAIL_LOG="$BATS_TEST_TMPDIR/whiptail.log"
    config >"$CONFIG"
    rm -f "$CONFIG".bak-*
    systemctl unmask "$FEED" "$MLAT" &>/dev/null || true
    systemctl enable "$FEED" &>/dev/null
}

teardown() {
    printf '#!/bin/sh\nexec sleep infinity\n' >"$IPATH/feed-flightsurf"
}

status() {
    systemctl restart "$FEED"
    run bash "$IPATH/status.sh"
    echo "$output"
}

# Answers for a reconfiguration with MLAT off that keeps every value, and one
# that changes the latitude.
KEEP=(no ok keep keep)
CHANGE=(no ok input:52.0 keep)

run_setup() {
    printf '%s\n' "$@" >"$WHIPTAIL_ANSWERS"
    rm -f "$WHIPTAIL_ANSWERS.count" "$WHIPTAIL_LOG"
    run bash "$IPATH/git/setup.sh"
    echo "$output"
    cat "$WHIPTAIL_LOG"
}

@test "status: data rising and server connected" {
    stub_feed 7 10
    status
    assert_success
    assert_output --partial "Feed service           Running"
    # The long value wraps under the value column: compare it unwrapped.
    flat=$(tr -s ' \n' ' ' <<<"$output")
    [[ $flat =~ Receiver\ data\ Detected\ \([0-9]+\ messages\ from\ 127\.0\.0\.1:30005\ in\ 2\ s\) ]] \
        || fail "receiver data line: $flat"
    assert_output --partial "FlightSurf connection  Connected to feed.flightsurf.io:36004"
    assert_output --partial "Server receipt         Unconfirmed: check your feeder page"
    assert_output --partial "https://flightsurf.io/feeders"
}

@test "status: connected but silent decoder, the input connection does not count" {
    stub_feed 0 10
    status
    assert_failure
    assert_output --partial "Receiver data          NOT detected"
    assert_output --partial "Connected to feed.flightsurf.io:36004"
}

@test "status: data rising but not connected to the server" {
    stub_feed 5 0
    status
    assert_failure
    assert_output --partial "Receiver data          Detected"
    assert_output --partial "FlightSurf connection  NOT connected"
}

@test "status: no statistics from the feed client" {
    printf '#!/bin/sh\nexec sleep infinity\n' >"$IPATH/feed-flightsurf"
    status
    assert_failure
    assert_output --partial "Receiver data          Unknown"
    assert_output --partial "FlightSurf connection  Unknown"
    assert_output --partial "Server receipt         Unconfirmed"
}

@test "status: stopped service" {
    systemctl stop "$FEED"
    run bash "$IPATH/status.sh"
    assert_failure
    assert_output --partial "Not running (flightsurf-feed is inactive)"
}

@test "status: terms not accepted" {
    config | sed 's/TERMS_ACCEPTED="1"/TERMS_ACCEPTED="0"/' >"$CONFIG"
    status
    assert_failure
    assert_output --partial "Running but NOT TRANSMITTING: terms not accepted"
}

@test "decoder unavailable: Save without starting saves, restarts nothing, exit 4" {
    config 127.0.0.1:30999 >"$CONFIG"
    systemctl restart "$FEED"
    pid=$(systemctl show -p MainPID --value "$FEED")
    run_setup "${CHANGE[@]}" menu:save yes
    assert_failure 4
    assert_output --partial "Not started: the decoder was not available"
    grep -q 'No ADS-B decoder answers at 127.0.0.1:30999' "$WHIPTAIL_LOG"
    ls "$CONFIG".bak-*
    assert_equal "$(systemctl show -p MainPID --value "$FEED")" "$pid"
}

@test "decoder unavailable: Edit source saves the new source, keeps its type and reports status" {
    config 127.0.0.1:30999 >"$CONFIG"
    # The timestamp format is kept, whatever the new port.
    sed -i 's/^INPUT_TYPE=.*/INPUT_TYPE="radarcape_gps"/' "$CONFIG"
    stub_feed 3 10
    run_setup "${KEEP[@]}" menu:retry menu:edit input:bad input:127.0.0.1:30005 yes
    assert_success
    grep -q 'Data source (not valid: bad' "$WHIPTAIL_LOG"
    run grep '^INPUT=' "$CONFIG"
    assert_output 'INPUT="127.0.0.1:30005"'
    run grep '^INPUT_TYPE=' "$CONFIG"
    assert_output 'INPUT_TYPE="radarcape_gps"'
}

@test "setup reports the four results after activating" {
    stub_feed 3 10
    run_setup "${CHANGE[@]}" yes
    assert_success
    assert_output --partial "Activated"
    assert_output --partial "Feed service           Running"
    assert_output --partial "Receiver data          Detected"
    assert_output --partial "Connected to feed.flightsurf.io:36004"
    assert_output --partial "Server receipt         Unconfirmed: check your feeder page"
}
