#!/usr/bin/env bats
# Terms enforcement in the feed and MLAT wrappers: no transmission without
# accepted terms; an older accepted version keeps transmitting while setup asks
# for the new one (configure.sh --terms-only).
# A newer required version is simulated by raising FS_TERMS_VERSION in the
# installed copies of the library; teardown puts them back.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

IPATH=/usr/local/share/flightsurf
CONFIG=/etc/default/flightsurf
FEED=flightsurf-feed
MLAT=flightsurf-mlat

config() {
    cat <<EOF
INPUT="127.0.0.1:30005"
INPUT_TYPE="dump1090"
USER="tester"
MLAT_ENABLED="true"
LATITUDE="51.5"
LONGITUDE="-0.1"
ALTITUDE="100m"
MLATSERVER="feed.flightsurf.io:36090"
UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
TERMS_ACCEPTED="$1"
EOF
}

setup() {
    export FLIGHTSURF_ACTIVATE_WAIT=2 FLIGHTSURF_SKIP_DECODER_CHECK=1
    export FLIGHTSURF_STATUS_WINDOW=0 FLIGHTSURF_STATUS_FIRST_WAIT=0 FLIGHTSURF_STATUS_CONNECT_WAIT=0
    export WHIPTAIL_ANSWERS="$BATS_TEST_TMPDIR/answers" WHIPTAIL_LOG="$BATS_TEST_TMPDIR/whiptail.log"
    rm -f "$CONFIG".bak-*
    systemctl unmask "$FEED" "$MLAT" &>/dev/null || true
    systemctl enable "$FEED" "$MLAT" &>/dev/null
    # Stubs that keep their name in the process list (no exec).
    printf '#!/bin/bash\nwhile :; do sleep 1; done\n' >"$IPATH/feed-flightsurf"
    cp "$IPATH/venv/bin/mlat-client" "$BATS_TEST_TMPDIR/mlat-client"
    printf '#!/bin/bash\nwhile :; do sleep 1; done\n' >"$IPATH/venv/bin/mlat-client"
}

teardown() {
    cp "$BATS_TEST_TMPDIR/mlat-client" "$IPATH/venv/bin/mlat-client"
    cp "$IPATH/git/scripts/flightsurf-lib.sh" "$IPATH/flightsurf-lib.sh"
    sed -i 's/^FS_TERMS_VERSION=2$/FS_TERMS_VERSION=1/' "$IPATH/git/scripts/flightsurf-lib.sh"
    cp "$IPATH/git/scripts/flightsurf-lib.sh" "$IPATH/flightsurf-lib.sh"
}

# require_version_2: this release now requires terms version 2.
require_version_2() {
    sed -i 's/^FS_TERMS_VERSION=1$/FS_TERMS_VERSION=2/' "$IPATH/flightsurf-lib.sh" "$IPATH/git/scripts/flightsurf-lib.sh"
}

# The MLAT wrapper itself waits 2 s before starting the client.
start() {
    systemctl restart "$FEED" "$MLAT"
    sleep 4
}

log() {
    journalctl -q -o cat _SYSTEMD_INVOCATION_ID="$(systemctl show -p InvocationID --value "$1")"
}

binary_runs() { pgrep -f "$IPATH/$1" >/dev/null; }

@test "no accepted terms: feed and MLAT do not transmit and log why" {
    config 0 >"$CONFIG"
    start
    run log "$FEED"
    assert_output --partial "NOT TRANSMITTING: the FlightSurf feeder terms (version 1) were never accepted"
    run log "$MLAT"
    assert_output --partial "were never accepted"
    if binary_runs feed-flightsurf; then fail "feed client started"; fi
    if binary_runs venv/bin/mlat-client; then fail "MLAT client started"; fi
}

@test "missing TERMS_ACCEPTED: no transmission" {
    config 1 | grep -v TERMS_ACCEPTED >"$CONFIG"
    start
    run log "$FEED"
    assert_output --partial "NOT TRANSMITTING"
    if binary_runs feed-flightsurf; then fail "feed client started"; fi
}

@test "accepted terms: feed and MLAT transmit" {
    config 1 >"$CONFIG"
    start
    binary_runs feed-flightsurf
    binary_runs venv/bin/mlat-client
}

@test "revised terms: an older accepted version keeps transmitting and logs the request" {
    config 1 >"$CONFIG"
    require_version_2
    start
    run log "$FEED"
    assert_output --partial "terms changed (version 2); still transmitting"
    binary_runs feed-flightsurf
    binary_runs venv/bin/mlat-client
    sleep 3
    binary_runs feed-flightsurf
}

@test "terms-only setup: accepting saves only TERMS_ACCEPTED and restarts" {
    config 1 >"$CONFIG"
    require_version_2
    start
    cp "$CONFIG" "$BATS_TEST_TMPDIR/old"
    printf '%s\n' yes >"$WHIPTAIL_ANSWERS"
    run bash "$IPATH/git/configure.sh" --terms-only
    echo "$output"
    assert_success
    assert_output --partial "Activated"
    grep -q 'The terms have changed since you last accepted them' "$WHIPTAIL_LOG"
    run diff "$BATS_TEST_TMPDIR/old" "$CONFIG"
    assert_output - <<'EOF'
10c10
< TERMS_ACCEPTED="1"
---
> TERMS_ACCEPTED="2"
EOF
    binary_runs feed-flightsurf
    binary_runs venv/bin/mlat-client
}

@test "terms-only setup: declining changes nothing" {
    config 1 >"$CONFIG"
    require_version_2
    cp "$CONFIG" "$BATS_TEST_TMPDIR/old"
    printf '%s\n' no >"$WHIPTAIL_ANSWERS"
    run bash "$IPATH/git/configure.sh" --terms-only
    assert_failure 1
    assert_output --partial "terms were not accepted"
    run diff "$BATS_TEST_TMPDIR/old" "$CONFIG"
    assert_success
}

@test "terms-only setup: nothing to do when the terms are accepted" {
    config 1 >"$CONFIG"
    : >"$WHIPTAIL_ANSWERS"
    run bash "$IPATH/git/configure.sh" --terms-only
    assert_success
    assert_output --partial "already accepted"
}

@test "terms-only setup: Escape from merged screen changes nothing" {
    config 1 >"$CONFIG"
    require_version_2
    cp "$CONFIG" "$BATS_TEST_TMPDIR/old"
    printf '%s\n' esc >"$WHIPTAIL_ANSWERS"
    run bash "$IPATH/git/configure.sh" --terms-only
    assert_failure 1
    run diff "$BATS_TEST_TMPDIR/old" "$CONFIG"
    assert_success
}
