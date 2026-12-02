#!/usr/bin/env bats
# Reconfiguring an installed feeder in a systemd container: checks the saved
# configuration and the service state for cancel, failed save, failed
# activation, disabled and masked services, MLAT changes and migration.
# Needs tests/integration/prepare.sh to have run, and /etc/default on a small
# tmpfs (for the failed-save test).

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

IPATH=/usr/local/share/flightsurf
CONFIG=/etc/default/flightsurf
FEED=flightsurf-feed
MLAT=flightsurf-mlat

# A config written by the old configure.sh, with local changes and no
# MLAT_ENABLED flag.
legacy_config() {
    local user=${1:-tester} lat=${2:-51.50000} lon=${3:--0.10000} alt=${4:-100m}
    cat <<EOF
INPUT="192.168.1.50:30005"
REDUCE_INTERVAL="0.5"

# feed name for checking MLAT sync
# also displayed on the MLAT map
USER="$user"

LATITUDE="$lat"
LONGITUDE="$lon"

ALTITUDE="$alt"

UAT_INPUT="192.168.1.50:30978"

RESULTS="--results beast,connect,127.0.0.1:30104"
RESULTS2=""
RESULTS3="--results beast,listen,30157"
RESULTS4="--results beast,connect,127.0.0.1:36634"
PRIVACY="--privacy"
INPUT_TYPE="dump1090"

TERMS_ACCEPTED="1"

MLATSERVER="feed.flightsurf.io:36090"
UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
TARGET="--net-connector feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005"
NET_OPTIONS="--net-heartbeat 60"
JSON_OPTIONS="--max-range 450"
CUSTOM_LOCAL_SETTING="keep me"
EOF
}

setup() {
    export FLIGHTSURF_ACTIVATE_WAIT=2 FLIGHTSURF_SKIP_DECODER_CHECK=1
    export FLIGHTSURF_STATUS_WINDOW=0 FLIGHTSURF_STATUS_FIRST_WAIT=0 FLIGHTSURF_STATUS_CONNECT_WAIT=0
    export WHIPTAIL_ANSWERS="$BATS_TEST_TMPDIR/answers" WHIPTAIL_LOG="$BATS_TEST_TMPDIR/whiptail.log"
    rm -f "$CONFIG" "$CONFIG".bak-* /etc/default/filler "$IPATH/lastlog"
    legacy_config >"$CONFIG"
    chmod 0644 "$CONFIG"
    printf '#!/bin/sh\nexec sleep infinity\n' >"$IPATH/feed-flightsurf"
    systemctl unmask "$FEED" "$MLAT" &>/dev/null || true
    systemctl enable "$FEED" "$MLAT" &>/dev/null
    systemctl restart "$FEED" "$MLAT"
    sleep 1
    OLD_SUM=$(sha256sum "$CONFIG")
    OLD_FEED_PID=$(main_pid "$FEED")
    OLD_MLAT_PID=$(main_pid "$MLAT")
}

teardown() {
    rm -f /etc/default/filler
}

main_pid() { systemctl show -p MainPID --value "$1"; }

# run_setup ANSWER...: runs setup.sh with the given whiptail answers.
run_setup() {
    printf '%s\n' "$@" >"$WHIPTAIL_ANSWERS"
    rm -f "$WHIPTAIL_ANSWERS.count" "$WHIPTAIL_LOG"
    run bash "$IPATH/git/setup.sh"
    echo "$output"
    cat "$WHIPTAIL_LOG"
}

# shellcheck source=/dev/null
value() { (unset USER; source "$CONFIG"; eval "printf '%s' \"\${$1}\""); }

assert_config_unchanged() {
    assert_equal "$(sha256sum "$CONFIG")" "$OLD_SUM"
    run ls "$CONFIG".bak-*
    assert_failure
}

assert_services_untouched() {
    assert_equal "$(main_pid "$FEED")" "$OLD_FEED_PID"
    assert_equal "$(main_pid "$MLAT")" "$OLD_MLAT_PID"
    assert_equal "$(systemctl is-enabled "$FEED")" enabled
    assert_equal "$(systemctl is-enabled "$MLAT")" enabled
}

# Answers for an MLAT-on reconfiguration that changes the latitude only.
CHANGE_LAT=(yes keep ok input:52.25000 keep keep yes)

@test "Esc at the first dialog changes nothing" {
    run_setup esc
    assert_failure 1
    assert_output --partial "Nothing was changed"
    assert_config_unchanged
    assert_services_untouched
}

@test "cancel at the final confirmation changes nothing" {
    run_setup yes keep ok input:52.25000 keep keep no
    assert_failure 1
    assert_output --partial "Nothing was changed"
    assert_config_unchanged
    assert_services_untouched
}

@test "reconfigure keeps other settings, saves with a backup and restarts without updating" {
    cp "$CONFIG" "$BATS_TEST_TMPDIR/old"
    run_setup "${CHANGE_LAT[@]}"
    assert_success
    assert_output --partial "Saved: $CONFIG"
    assert_output --partial "Activated"
    run diff "$BATS_TEST_TMPDIR/old" "$CONFIG"
    assert_output - <<'EOF'
8c8
< LATITUDE="51.50000"
---
> LATITUDE="52.25000"
29a30
> MLAT_ENABLED="true"
EOF
    assert_equal "$(cat "$CONFIG".bak-*)" "$(cat "$BATS_TEST_TMPDIR/old")"
    assert_equal "$(stat -c %a "$CONFIG")" 644
    # update.sh was not run (it would create lastlog and rebuild).
    [[ ! -e $IPATH/lastlog ]]
    [[ $(main_pid "$FEED") != "$OLD_FEED_PID" ]]
    [[ $(main_pid "$MLAT") != "$OLD_MLAT_PID" ]]
    systemctl is-active --quiet "$FEED"
    systemctl is-active --quiet "$MLAT"
}

@test "the prompts are prefilled with the saved values" {
    run_setup "${CHANGE_LAT[@]}"
    assert_success
    grep -q 'Feeder MLAT Name.* 78 tester$' "$WHIPTAIL_LOG"
    grep -q 'Receiver Longitude.* 78 -0.10000$' "$WHIPTAIL_LOG"
    grep -q 'Altitude above sea level.* 78 100m$' "$WHIPTAIL_LOG"
}

@test "no changes: nothing saved, services untouched" {
    # The legacy config gets MLAT_ENABLED once; a second run changes nothing.
    run_setup "${CHANGE_LAT[@]}"
    assert_success
    rm -f "$CONFIG".bak-*
    OLD_SUM=$(sha256sum "$CONFIG")
    OLD_FEED_PID=$(main_pid "$FEED")
    OLD_MLAT_PID=$(main_pid "$MLAT")
    run_setup yes keep ok keep keep keep ok
    assert_success
    assert_output --partial "No changes"
    assert_config_unchanged
    assert_services_untouched
}

@test "invalid coordinates and altitude are asked again" {
    run_setup yes keep ok input:12abc input:90.5 input:-90 input:-180.1 input:180 input:100 input:-12ft yes
    assert_success
    assert_equal "$(value LATITUDE)" -90
    assert_equal "$(value LONGITUDE)" 180
    assert_equal "$(value ALTITUDE)" -3.66
    grep -q 'not valid: 12abc' "$WHIPTAIL_LOG"
    grep -q 'not valid: -180.1' "$WHIPTAIL_LOG"
}

@test "failed save keeps the old config and does not touch the services" {
    dd if=/dev/zero of=/etc/default/filler bs=4k 2>/dev/null || true
    run_setup "${CHANGE_LAT[@]}"
    assert_failure 2
    assert_output --partial "NOT SAVED"
    rm -f /etc/default/filler
    assert_config_unchanged
    run ls -A /etc/default
    refute_output --partial ".flightsurf.tmp"
    assert_services_untouched
}

@test "failed activation keeps the new config and the backup, and prints the restore command" {
    cp "$CONFIG" "$BATS_TEST_TMPDIR/old"
    printf '#!/bin/sh\nexit 1\n' >"$IPATH/feed-flightsurf"
    run_setup "${CHANGE_LAT[@]}"
    assert_failure 3
    assert_output --partial "Saved: $CONFIG"
    assert_output --partial "NOT ACTIVATED"
    assert_output --partial "$FEED: FAILED"
    assert_equal "$(value LATITUDE)" 52.25000
    backup=$(ls "$CONFIG".bak-*)
    assert_equal "$(cat "$backup")" "$(cat "$BATS_TEST_TMPDIR/old")"
    assert_output --partial "sudo cp -p '$backup' '$CONFIG'"
}

@test "a disabled feed service and a masked mlat service stay as they are" {
    systemctl disable --now "$FEED" &>/dev/null
    systemctl mask --now "$MLAT" &>/dev/null
    run_setup "${CHANGE_LAT[@]}"
    assert_success
    assert_output --partial "$FEED: disabled and stopped, left as it is"
    assert_output --partial "$MLAT: masked, left as it is"
    assert_equal "$(systemctl is-enabled "$FEED")" disabled
    assert_equal "$(systemctl is-active "$FEED")" inactive
    assert_equal "$(systemctl is-enabled "$MLAT")" masked
    assert_equal "$(value LATITUDE)" 52.25000
}

@test "a disabled mlat service stays disabled when MLAT stays on" {
    systemctl disable --now "$MLAT" &>/dev/null
    run_setup "${CHANGE_LAT[@]}"
    assert_success
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    assert_equal "$(systemctl is-active "$MLAT")" inactive
    systemctl is-active --quiet "$FEED"
}

@test "switching MLAT off stops and disables flightsurf-mlat, and keeps the name" {
    run_setup no ok keep keep yes
    assert_success
    assert_equal "$(value MLAT_ENABLED)" false
    assert_equal "$(value USER)" tester
    assert_equal "$(value ALTITUDE)" 100m
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    assert_equal "$(systemctl is-active "$MLAT")" inactive
    systemctl is-active --quiet "$FEED"
}

@test "switching MLAT on enables and starts flightsurf-mlat" {
    legacy_config 0 51.5 -0.1 0 >"$CONFIG"
    systemctl disable --now "$MLAT" &>/dev/null
    run_setup yes input:newname ok keep keep input:78m yes
    assert_success
    assert_equal "$(value MLAT_ENABLED)" true
    assert_equal "$(value USER)" newname
    assert_equal "$(value ALTITUDE)" 78m
    assert_equal "$(systemctl is-enabled "$MLAT")" enabled
    systemctl is-active --quiet "$MLAT"
}

@test "legacy USER=0 config: MLAT defaults to off and the flag is written" {
    legacy_config 0 51.5 -0.1 0 >"$CONFIG"
    run_setup no ok keep keep yes
    assert_success
    grep -q -- '--defaultno --yesno Enable MLAT' "$WHIPTAIL_LOG"
    assert_equal "$(value MLAT_ENABLED)" false
    assert_equal "$(value USER)" 0
}

@test "inconsistent legacy values: setup explains, MLAT stays off until answered" {
    legacy_config tester 0 -0.1 >"$CONFIG"
    systemctl restart "$MLAT"
    sleep 1
    journalctl -u "$MLAT" --no-pager | grep -q "MLAT DISABLED: the MLAT name and location settings conflict"
    run_setup ok no ok input:51.5 keep yes
    assert_success
    grep -q 'Your current settings conflict' "$WHIPTAIL_LOG"
    grep -q -- '--defaultno --yesno Enable MLAT' "$WHIPTAIL_LOG"
    assert_equal "$(value MLAT_ENABLED)" false
}

@test "an invalid MLAT_ENABLED never enables MLAT" {
    { legacy_config; echo 'MLAT_ENABLED="yes"'; } >"$CONFIG"
    systemctl restart "$MLAT"
    sleep 1
    journalctl -u "$MLAT" --no-pager | grep -q 'MLAT DISABLED: configuration error: MLAT_ENABLED is "yes"'
}

@test "a symlinked config stays a symlink" {
    mv "$CONFIG" /etc/default/flightsurf.real
    ln -s /etc/default/flightsurf.real "$CONFIG"
    run_setup "${CHANGE_LAT[@]}"
    assert_success
    [[ -L $CONFIG ]]
    assert_equal "$(value LATITUDE)" 52.25000
    rm -f "$CONFIG" /etc/default/flightsurf.real*
}

@test "fresh setup asks for MLAT without a conflicting legacy settings warning" {
    rm -f "$CONFIG"
    run_setup yes no ok input:51.5 input:-0.1 yes
    assert_success
    if grep -q 'Your current settings conflict' "$WHIPTAIL_LOG"; then
        fail "fresh setup was presented as a conflicting legacy configuration"
    fi
    # A fresh setup suggests MLAT (Yes is preselected).
    grep -q -- '--title MLAT --yesno Enable MLAT' "$WHIPTAIL_LOG"
    # Without MLAT an approximate location is enough.
    grep -q "MLAT is off" "$WHIPTAIL_LOG"
    grep -q "receiver's approximate latitude" "$WHIPTAIL_LOG"
    if grep -q 'MLAT DISABLED' "$WHIPTAIL_LOG"; then fail "old MLAT off message shown"; fi
    assert_equal "$(value MLAT_ENABLED)" false
    assert_equal "$(value TERMS_ACCEPTED)" 1
    # Terms box: introduction, then version and link, then the keyboard controls.
    terms=$(cat "$WHIPTAIL_LOG")  # the terms box spans several log lines
    [[ $terms == *"Share your receiver's aircraft data"*"feeder terms, also at"*"blob/main/TERMS.md"*"KEYBOARD CONTROLS"* ]] \
        || fail "terms box order or contents: $terms"
    assert_equal "$(grep -c -- '--title FlightSurf setup and terms' "$WHIPTAIL_LOG")" 1
    grep -q -- '--yes-button Decline --no-button Accept --defaultno --yesno' "$WHIPTAIL_LOG"
    if grep -q -- '--textbox' "$WHIPTAIL_LOG"; then fail "separate terms viewer was shown"; fi
}

@test "MLAT name: spaces around it are dropped and a too long name is asked again" {
    long=$(printf 'n%.0s' {1..33})
    run_setup yes "input:$long" "input:  new name  " ok keep keep "input:78 M" yes
    assert_success
    grep -q 'Feeder MLAT Name (too long: at most 32 characters)' "$WHIPTAIL_LOG"
    assert_equal "$(value USER)" "new name"
    assert_equal "$(value ALTITUDE)" 78m
}
