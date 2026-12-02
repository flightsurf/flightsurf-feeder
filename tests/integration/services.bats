#!/usr/bin/env bats
# Service state after update.sh (fs_update_services, the step update.sh runs
# once the unit files are installed), and the second MLAT client.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

IPATH=/usr/local/share/flightsurf
CONFIG=/etc/default/flightsurf
FEED=flightsurf-feed
MLAT=flightsurf-mlat
MLAT2=flightsurf-mlat2

config() {
    cat <<EOF
INPUT="127.0.0.1:30005"
INPUT_TYPE="dump1090"
USER="tester"
MLAT_ENABLED="$1"
LATITUDE="51.5"
LONGITUDE="-0.1"
ALTITUDE="100m"
MLATSERVER="feed.flightsurf.io:36090"
UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
RESULTS="--results beast,connect,127.0.0.1:30104"
RESULTS2="--results basestation,listen,31009"
RESULTS3="--results beast,listen,30157"
TERMS_ACCEPTED="1"
EOF
}

setup() {
    export FLIGHTSURF_ACTIVATE_WAIT=2
    # shellcheck source=scripts/flightsurf-lib.sh
    source "$IPATH/flightsurf-lib.sh"
    config true >"$CONFIG"
    rm -f "$IPATH/mlat-state" /tmp/mlat-client-args.*
    systemctl unmask "$FEED" "$MLAT" &>/dev/null || true
    systemctl enable "$FEED" "$MLAT" &>/dev/null
    systemctl restart "$FEED" "$MLAT"
}

teardown() {
    systemctl disable --now "$MLAT2" &>/dev/null || true
    rm -f /lib/systemd/system/$MLAT2.service
    systemctl daemon-reload
}

update_services() {
    run fs_update_services "$@"
    echo "$output"
}

@test "update: disabled feed and masked mlat stay as they are" {
    systemctl disable --now "$FEED" &>/dev/null
    systemctl mask --now "$MLAT" &>/dev/null
    update_services no no enabled
    assert_success
    assert_equal "$(systemctl is-enabled "$FEED")" disabled
    assert_equal "$(systemctl is-active "$FEED")" inactive
    assert_equal "$(systemctl is-enabled "$MLAT")" masked
}

@test "update: disabled mlat stays disabled while MLAT_ENABLED is unchanged" {
    systemctl disable --now "$MLAT" &>/dev/null
    fs_record_mlat_state enabled
    update_services no no enabled
    assert_success
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    assert_equal "$(systemctl is-active "$MLAT")" inactive
    systemctl is-active --quiet "$FEED"
}

@test "update: older install without a recorded state counts MLAT as unchanged" {
    systemctl disable --now "$MLAT" &>/dev/null
    update_services no no enabled
    assert_success
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    assert_equal "$(cat "$IPATH/mlat-state")" enabled
}

@test "update: MLAT_ENABLED changed to true enables flightsurf-mlat" {
    systemctl disable --now "$MLAT" &>/dev/null
    fs_record_mlat_state disabled
    update_services no no enabled
    assert_success
    assert_equal "$(systemctl is-enabled "$MLAT")" enabled
    systemctl is-active --quiet "$MLAT"
}

@test "update: MLAT_ENABLED changed to false disables flightsurf-mlat" {
    config false >"$CONFIG"
    fs_record_mlat_state enabled
    update_services no no disabled
    assert_success
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    assert_equal "$(systemctl is-active "$MLAT")" inactive
}

@test "update: first install enables the services" {
    systemctl disable --now "$FEED" "$MLAT" &>/dev/null
    update_services yes yes enabled
    assert_success
    assert_equal "$(systemctl is-enabled "$FEED")" enabled
    assert_equal "$(systemctl is-enabled "$MLAT")" enabled
    systemctl is-active --quiet "$FEED"
    systemctl is-active --quiet "$MLAT"
}

@test "update: first install with MLAT off leaves flightsurf-mlat disabled" {
    config false >"$CONFIG"
    systemctl disable --now "$FEED" "$MLAT" &>/dev/null
    update_services yes yes disabled
    assert_success
    assert_equal "$(systemctl is-enabled "$FEED")" enabled
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
}

@test "second MLAT client: uses its port and one results option" {
    run bash "$IPATH/second-mlat.sh" 36091
    assert_success
    sleep 3
    systemctl is-active --quiet "$MLAT2"
    run cat /tmp/mlat-client-args.2
    assert_output --partial "--server feed.flightsurf.io:36091"
    assert_output --partial "--results beast,connect,127.0.0.1:30104"
    refute_output --partial "31009"
}

@test "second MLAT client: custom results option" {
    run bash "$IPATH/second-mlat.sh" 36091 "--results beast,connect,127.0.0.1:30105"
    assert_success
    sleep 3
    run cat /tmp/mlat-client-args.2
    assert_output --partial "--results beast,connect,127.0.0.1:30105"
    refute_output --partial "30104"
}

@test "second MLAT client: follows MLAT_ENABLED=false" {
    config false >"$CONFIG"
    run bash "$IPATH/second-mlat.sh" 36091
    assert_success
    assert_output --partial "flightsurf-mlat2 idles"
    sleep 3
    [[ ! -e /tmp/mlat-client-args.2 ]]
    journalctl -u "$MLAT2" --no-pager | grep -q "MLAT DISABLED"
}

@test "second MLAT client: switching MLAT off in setup idles it too" {
    bash "$IPATH/second-mlat.sh" 36091
    sleep 3
    [[ -e /tmp/mlat-client-args.2 ]]
    rm -f /tmp/mlat-client-args.2
    config false >"$CONFIG"
    run fs_apply enabled disabled
    assert_success
    assert_output --partial "$MLAT2: restarted"
    sleep 3
    [[ ! -e /tmp/mlat-client-args.2 ]]
    journalctl -u "$MLAT2" --no-pager | grep -q "MLAT DISABLED"
}

@test "second MLAT client: rejects a bad port" {
    run bash "$IPATH/second-mlat.sh" "36091; rm"
    assert_failure
    [[ ! -e /lib/systemd/system/$MLAT2.service ]]
}
