#!/usr/bin/env bats
load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

setup() {
    # shellcheck source=scripts/flightsurf-lib.sh
    source "$BATS_TEST_DIRNAME/../../scripts/flightsurf-lib.sh"
    export FLIGHTSURF_CONFIG="$BATS_TEST_TMPDIR/config"
    FS_UUID_DEFAULT="$BATS_TEST_TMPDIR/uuid"
    echo 12345678-1234-1234-1234-123456789abc > "$FS_UUID_DEFAULT"
    export CFG_HAS_MLAT_ENABLED=1 CFG_MLAT_ENABLED=false CFG_INPUT=127.0.0.1:30005
    export LC_ALL=C.UTF-8
}

# result SERVICE RECEIVER SERVER MLAT: kinds only, with sample texts.
result() {
    run fs_setup_result "$1" "service text" "$2" "receiver text" "$3" "server text" "$4" "mlat text"
}

@test "installation result: all good shows the green banner, checklist, UUID box and commands" {
    result ok ok ok ok
    assert_success
    assert_output --partial 'FLIGHTSURF  ·  SETUP COMPLETE'
    assert_output --partial 'FlightSurf is installed and sending data.'
    assert_output --partial '✔  Feed service           service text'
    assert_output --partial '?  Server receipt         Unconfirmed: claim your feeder to check'
    assert_output --partial 'YOUR FEEDER UUID'
    assert_output --partial '│   12345678-1234-1234-1234-123456789abc'
    assert_output --partial 'Keep it private'
    assert_output --partial 'https://flightsurf.io/feeders'
    assert_output --partial "sudo $FS_STATUS_COMMAND"
    assert_output --partial "sudo $FS_SHOW_UUID_COMMAND"
    # Not a terminal: no colour codes in logs.
    refute_output --partial $'\e['
}

@test "installation result: every line fits in 78 columns" {
    result ok bad ok off
    while IFS= read -r line; do
        # A URL cannot be wrapped.
        [[ $line != *https://* ]] || continue
        ((${#line} <= 78)) || fail "too wide (${#line}): $line"
    done <<<"$output"
}

@test "installation result: without UTF-8 the boxes and marks are ASCII" {
    export LC_ALL=C
    result ok bad ok off
    assert_output --partial '+------'
    assert_output --partial '!!  Receiver data'
    assert_output --partial '--  MLAT'
    refute_output --partial '✔'
}

@test "installation result: silent decoder shows UUID, claim URL and data-source next step" {
    result ok bad ok off
    assert_success
    assert_output --partial 'SETUP COMPLETE'
    assert_output --partial 'Waiting for aircraft data.'
    assert_output --partial '✘  Receiver data'
    assert_output --partial '12345678-1234-1234-1234-123456789abc'
    assert_output --partial 'Make sure your decoder sends aircraft data to 127.0.0.1:30005.'
}

@test "installation result: failed service cannot claim success" {
    result bad warn bad off
    assert_success
    assert_output --partial 'SETUP NEEDS ATTENTION'
    assert_output --partial 'sudo journalctl -u flightsurf-feed -n 20'
    refute_output --partial 'SETUP COMPLETE'
}

@test "installation result: missing UUID is explicit and has a recovery command" {
    rm "$FS_UUID_DEFAULT"
    result ok ok ok ok
    assert_success
    assert_output --partial 'SETUP NEEDS ATTENTION'
    assert_output --partial 'Unavailable: run sudo'
    assert_output --partial 'Retrieve or check the feeder UUID'
    refute_output --partial 'No such file'
}

@test "installation result: enabled MLAT failure requires attention" {
    result ok ok ok bad
    assert_success
    assert_output --partial 'SETUP NEEDS ATTENTION'
    assert_output --partial 'sudo journalctl -u flightsurf-mlat -n 20'
}

@test "installation result: unaccepted terms directs the user to setup" {
    result terms warn bad off
    assert_success
    assert_output --partial 'Review and accept the feeder terms'
    assert_output --partial 'SETUP NEEDS ATTENTION'
}

@test "installation result: no server connection does not claim to send data" {
    result ok ok bad off
    assert_output --partial 'SETUP NEEDS ATTENTION'
    assert_output --partial 'installed but not connected to the FlightSurf server'
    refute_output --partial 'sending data'
}

@test "a long checklist value wraps under the value column" {
    LC_ALL=C
    fs_style plain
    FS_UI_W=72
    run fs_ui_row bad "Receiver data" "NOT detected: no messages from 127.0.0.1:30005 in 30 s"
    assert_line --index 0 "  !!  Receiver data          NOT detected: no messages from"
    assert_line --index 1 "                             127.0.0.1:30005 in 30 s"
    while IFS= read -r line; do
        ((${#line} <= 72)) || fail "too wide (${#line}): $line"
    done <<<"$output"
}

@test "a wrapped value keeps a number with its unit" {
    LC_ALL=C
    fs_style plain
    FS_UI_W=72
    run fs_ui_row ok "Receiver data" "Detected (14 messages from 127.0.0.1:30005 in 2 s)"
    refute_line --regexp '^ +s\)$'
    assert_output --partial "in 2 s)"
}

@test "result dialog height fits the content and the terminal" {
    body=$(printf 'line %s\n' {1..27})
    # Fits a tall terminal (OK keeps the focus); scrolls on a short one.
    assert_equal "$(fs_dialog_height "$body" 60)" "34 fit"
    assert_equal "$(fs_dialog_height "$body" 24)" "22 scroll"
    # A 100-column line wraps onto two lines.
    long=$(printf '%0100d' 0)
    assert_equal "$(fs_dialog_height "$long" 60)" "9 fit"
    # In a 50-column box (44 usable) the same line takes three.
    assert_equal "$(fs_dialog_height "$long" 60 50)" "10 fit"
}

@test "result dialog width follows the terminal" {
    assert_equal "$(fs_dialog_width 120)" 78
    assert_equal "$(fs_dialog_width 60)" 58
    assert_equal "$(fs_dialog_width 30)" 40
    assert_equal "$(fs_dialog_width junk)" 78
}

@test "installation result: no decoder shows where to get one" {
    # shellcheck disable=SC2317 # invoked indirectly by the sourced helper
    fs_decoder_reachable() { return 1; }
    result ok bad ok off
    assert_output --partial 'NO DECODER ANSWERS AT 127.0.0.1:30005'
    assert_output --partial 'adsb-scripts/wiki/Automatic-installation-for-readsb'
    assert_output --partial "sudo $FS_SETUP_COMMAND"
}

@test "installation result: a reachable decoder shows no decoder help" {
    # shellcheck disable=SC2317 # invoked indirectly by the sourced helper
    fs_decoder_reachable() { return 0; }
    result ok bad ok off
    refute_output --partial 'NO DECODER ANSWERS'
}

@test "installation result: with data, the optional web interface is shown if installed" {
    FS_IPATH=$BATS_TEST_TMPDIR
    mkdir -p "$FS_IPATH/git"
    result ok ok ok off
    refute_output --partial 'Web interface'
    touch "$FS_IPATH/git/install-or-update-interface.sh"
    result ok ok ok off
    assert_output --partial "Web interface:"
    assert_output --partial "sudo bash $FS_IPATH/git/install-or-update-interface.sh"
}

@test "MLAT line: enabled MLAT that is not running is a failure" {
    export CFG_MLAT_ENABLED=true CFG_USER=tester CFG_LATITUDE=51.5 CFG_LONGITUDE=-0.1
    # shellcheck disable=SC2317 # invoked indirectly by the sourced helper
    systemctl() { return 1; }
    run fs_mlat_result
    assert_output 'bad Failed: flightsurf-mlat is not running'
    export CFG_MLAT_ENABLED=false
    run fs_mlat_result
    assert_output 'off Off'
}

@test "status report preserves earlier output when appended to a log" {
    systemctl() { echo inactive; return 1; }
    fs_server_connection() { echo disconnected; return 1; }
    export FLIGHTSURF_STATUS_CONNECT_WAIT=0
    echo earlier-installation-output > "$BATS_TEST_TMPDIR/install.log"
    fs_status_report >> "$BATS_TEST_TMPDIR/install.log" || true
    run cat "$BATS_TEST_TMPDIR/install.log"
    assert_output --partial earlier-installation-output
    assert_output --partial 'FlightSurf feeder status'
    assert_output --partial 'UUID  12345678-1234-1234-1234-123456789abc'
}
