#!/usr/bin/env bats
# Unit tests for scripts/flightsurf-lib.sh: validation, the MLAT rule, and
# loading, merging and saving the configuration. Runs on Debian bookworm,
# whose awk is mawk.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

setup() {
    # shellcheck source=scripts/flightsurf-lib.sh
    source "$BATS_TEST_DIRNAME/../../scripts/flightsurf-lib.sh"
    DIR=$(mktemp -d)
}

teardown() {
    rm -rf "$DIR"
}

@test "awk is mawk" {
    run readlink -f "$(command -v awk)"
    assert_output /usr/bin/mawk
}

@test "latitude: valid values, bounds inclusive" {
    for v in 0 0.00000 32.36291 -32.36291 +45 90 -90 90.0 -90.00000 .5 -.5 5.; do
        fs_valid_lat "$v" || fail "rejected '$v'"
    done
}

@test "latitude: invalid values" {
    for v in 12abc abc "" " 12" "12 " 90.00001 -90.1 91 1e1 0x10 12,5 - . "1.2.3" "--1" inf nan; do
        if fs_valid_lat "$v"; then fail "accepted '$v'"; fi
    done
}

@test "longitude: valid values, bounds inclusive" {
    for v in 0 -64.71492 180 -180 179.99999 -180.0; do
        fs_valid_lon "$v" || fail "rejected '$v'"
    done
}

@test "longitude: invalid values" {
    for v in 12abc 180.00001 -181 "" 1e2 "64.7 W"; do
        if fs_valid_lon "$v"; then fail "accepted '$v'"; fi
    done
}

@test "altitude input needs digits plus m or ft; case and spaces do not matter" {
    for v in 255ft 78m -10ft -3m 12.5m 0m "255 ft" 255FT " 78 M "; do
        fs_valid_alt_input "$v" || fail "rejected '$v'"
    done
    for v in "" 0 255 ft m -ft 255 12.m 1e2m 255feet; do
        if fs_valid_alt_input "$v"; then fail "accepted '$v'"; fi
    done
}

@test "altitude: negative values are stored as plain metres" {
    assert_equal "$(fs_normalize_alt 255ft)" 255ft
    assert_equal "$(fs_normalize_alt 78m)" 78m
    assert_equal "$(fs_normalize_alt -10ft)" -3.05
    assert_equal "$(fs_normalize_alt -3m)" -3
    assert_equal "$(fs_normalize_alt "255 FT")" 255ft
    assert_equal "$(fs_normalize_alt "-10 Ft")" -3.05
    assert_equal "$(fs_alt_for_display -3.05)" -3.05m
    assert_equal "$(fs_alt_for_display 255ft)" 255ft
    fs_valid_alt_stored -3.05
}

@test "MLAT name is sanitized" {
    assert_equal "$(fs_sanitize_name 'william34-london')" william34-london
    # shellcheck disable=SC2016 # literal $ on purpose
    assert_equal "$(fs_sanitize_name 'a b$c"[d]')" 'a b_c__d_'
    assert_equal "$(fs_sanitize_name '  william34 london  ')" 'william34 london'
    assert_equal "$(fs_sanitize_name '   ')" ''
}

# fs_mlat_state FLAG_PRESENT FLAG USER LATITUDE LONGITUDE
@test "MLAT rule: explicit flag decides" {
    run fs_mlat_state 1 true 0 0 0
    assert_success
    assert_output enabled
    run fs_mlat_state 1 false alice 51.5 -0.1
    assert_failure
    assert_output disabled
}

@test "MLAT rule: invalid or empty flag is never enabled" {
    for flag in "" yes 1 TRUE on enabled "true "; do
        run fs_mlat_state 1 "$flag" alice 51.5 -0.1
        assert_failure
        assert_output invalid
    done
}

@test "MLAT rule (legacy): USER 0 or disable is off" {
    run fs_mlat_state 0 "" 0 51.5 -0.1
    assert_failure
    assert_output disabled
    run fs_mlat_state 0 "" disable 51.5 -0.1
    assert_failure
    assert_output disabled
}

@test "MLAT rule (legacy): a coordinate of exactly 0 is off and needs an answer" {
    run fs_mlat_state 0 "" alice 0 -0.1
    assert_failure
    assert_output inconsistent
    run fs_mlat_state 0 "" alice 51.5 0
    assert_failure
    assert_output inconsistent
}

@test "MLAT rule (legacy): 0.00000 is a real coordinate, MLAT on" {
    run fs_mlat_state 0 "" alice 0.00000 0.00000
    assert_success
    assert_output enabled
}

@test "MLAT rule (legacy): empty values are off and need an answer" {
    run fs_mlat_state 0 "" "" 51.5 -0.1
    assert_output inconsistent
    run fs_mlat_state 0 "" alice "" -0.1
    assert_output inconsistent
    run fs_mlat_state 0 "" alice 51.5 ""
    assert_output inconsistent
}

@test "MLAT rule (legacy): valid location is on" {
    run fs_mlat_state 0 "" alice 51.50735 -0.12776
    assert_success
    assert_output enabled
}

@test "config load: values, presence, and no leak of the caller's USER" {
    cat >"$DIR/cfg" <<'EOF'
USER="alice"
LATITUDE="51.5"
MLAT_ENABLED=""
EOF
    USER=root fs_config_load "$DIR/cfg"
    assert_equal "$CFG_USER" alice
    assert_equal "$CFG_HAS_MLAT_ENABLED" 1
    assert_equal "$CFG_MLAT_ENABLED" ""
    assert_equal "$CFG_HAS_LONGITUDE" 0
    echo 'LATITUDE="1"' >"$DIR/nouser"
    USER=root fs_config_load "$DIR/nouser"
    assert_equal "$CFG_HAS_USER" 0
}

@test "config load: missing file gives no values" {
    fs_config_load "$DIR/missing"
    assert_equal "$CFG_HAS_USER" 0
}

@test "merge: replaces given keys, keeps everything else byte for byte" {
    cat >"$DIR/old" <<'EOF'
# a comment
INPUT="192.168.1.5:30005"
USER="alice"
LATITUDE="1.0"
RESULTS="--results beast,connect,127.0.0.1:30104"
PRIVACY="--privacy"
  export CUSTOM=keep
LATITUDE="2.0"
EOF
    fs_config_merge "$DIR/old" "$DIR/new" LATITUDE 51.5 MLAT_ENABLED true
    run diff "$DIR/old" "$DIR/new"
    assert_output - <<'EOF'
4c4
< LATITUDE="1.0"
---
> LATITUDE="51.5"
8c8,9
< LATITUDE="2.0"
---
> LATITUDE="51.5"
> MLAT_ENABLED="true"
EOF
}

@test "merge: values survive quoting round trip" {
    # shellcheck disable=SC2016 # literal $ and backticks on purpose
    value='a "b" $c `d` \e'
    fs_config_merge "$DIR/missing" "$DIR/new" USER "$value"
    fs_config_load "$DIR/new"
    assert_equal "$CFG_USER" "$value"
}

@test "merge: rejects invalid keys" {
    run fs_config_merge "$DIR/missing" "$DIR/new" "BAD KEY" x
    assert_failure
}

@test "save: atomic replace with backup, mode and symlink kept" {
    echo 'USER="old"' >"$DIR/real"
    chmod 0640 "$DIR/real"
    ln -s "$DIR/real" "$DIR/link"
    echo 'USER="new"' >"$DIR/new"
    fs_config_save "$DIR/link" "$DIR/new"
    [[ -L $DIR/link ]] || fail "symlink replaced"
    assert_equal "$(cat "$DIR/real")" 'USER="new"'
    assert_equal "$(stat -c %a "$DIR/real")" 640
    assert_equal "$(cat "$FS_LAST_BACKUP")" 'USER="old"'
    [[ $FS_LAST_BACKUP == "$DIR/real.bak-"* ]] || fail "backup at $FS_LAST_BACKUP"
    run find "$DIR" -name '.flightsurf.tmp.*'
    assert_output ""
}

@test "save: new file gets mode 644 and no backup" {
    echo 'USER="new"' >"$DIR/new"
    fs_config_save "$DIR/cfg" "$DIR/new"
    assert_equal "$(stat -c %a "$DIR/cfg")" 644
    assert_equal "$FS_LAST_BACKUP" ""
}

@test "save: failure keeps the old file and leaves no temp file" {
    echo 'USER="old"' >"$DIR/cfg"
    run fs_config_save "$DIR/cfg" "$DIR/does-not-exist"
    assert_failure
    assert_equal "$(cat "$DIR/cfg")" 'USER="old"'
    run find "$DIR" -name '.flightsurf.tmp.*' -o -name 'cfg.bak-*'
    assert_output ""
}

@test "save: unwritable directory fails without touching anything" {
    run fs_config_save "$DIR/no-such-dir/cfg" /dev/null
    assert_failure
}

legacy() {
    printf 'USER="%s"\nLATITUDE="%s"\nLONGITUDE="%s"\nUAT_INPUT="x"\nUUID_FILE="y"\nTARGET="t"\n' "$@"
}

@test "migrate: legacy MLAT state is written as the flag" {
    legacy alice 51.5 -0.1 >"$DIR/on"
    legacy 0 51.5 -0.1 >"$DIR/off"
    legacy disable 0 0 >"$DIR/off2"
    for f in on off off2; do fs_config_migrate "$DIR/$f"; done
    fs_config_load "$DIR/on"; assert_equal "$CFG_MLAT_ENABLED" true
    fs_config_load "$DIR/off"; assert_equal "$CFG_MLAT_ENABLED" false
    fs_config_load "$DIR/off2"; assert_equal "$CFG_MLAT_ENABLED" false
}

@test "migrate: inconsistent legacy values leave the flag unset and the file alone" {
    legacy alice 0 -0.1 >"$DIR/cfg"
    cp "$DIR/cfg" "$DIR/before"
    fs_config_migrate "$DIR/cfg"
    run diff "$DIR/before" "$DIR/cfg"
    assert_success
    run ls "$DIR"/cfg.bak-*
    assert_failure
}

@test "migrate: an existing flag is never rewritten" {
    { legacy 0 0 0; echo 'MLAT_ENABLED="true"'; } >"$DIR/cfg"
    fs_config_migrate "$DIR/cfg"
    fs_config_load "$DIR/cfg"
    assert_equal "$CFG_MLAT_ENABLED" true
}

@test "migrate: adds missing settings and moves the old feed target" {
    cat >"$DIR/cfg" <<'CFG'
USER="alice"
LATITUDE="51.5"
LONGITUDE="-0.1"
TARGET="--net-connector feed.flightsurf.io,30004,beast_reduce_out,feed.flightsurf.io,64004"
CFG
    fs_config_migrate "$DIR/cfg"
    fs_config_load "$DIR/cfg"
    assert_equal "$CFG_UAT_INPUT" 127.0.0.1:30978
    assert_equal "$CFG_UUID_FILE" "--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
    assert_equal "$CFG_TARGET" "--net-connector feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005"
    [[ -n $FS_LAST_BACKUP && -e $FS_LAST_BACKUP ]]
}

@test "UUID path: from UUID_FILE in the config, else the default" {
    export FLIGHTSURF_CONFIG="$DIR/cfg" FS_UUID_DEFAULT="$DIR/ipath/flightsurf-uuid"
    run fs_uuid_path
    assert_output "$DIR/ipath/flightsurf-uuid"
    echo 'UUID_FILE="--uuid-file /data/my-uuid"' >"$DIR/cfg"
    run fs_uuid_path
    assert_output /data/my-uuid
    echo 'UUID_FILE="--uuid-file=/data/other"' >"$DIR/cfg"
    run fs_uuid_path
    assert_output /data/other
    echo 'UUID_FILE=""' >"$DIR/cfg"
    run fs_uuid_path
    assert_output "$DIR/ipath/flightsurf-uuid"
}

@test "recorded MLAT state: falls back when missing or unknown" {
    FS_IPATH=$DIR FS_STATE_DIR=$DIR
    run fs_recorded_mlat_state enabled
    assert_output enabled
    fs_record_mlat_state disabled
    run fs_recorded_mlat_state enabled
    assert_output disabled
    echo junk >"$DIR/mlat-state"
    run fs_recorded_mlat_state enabled
    assert_output enabled
}

## TERMS

terms_env() {
    FS_TERMS_VERSION=3
}

@test "terms: the required version or a newer one is accepted" {
    terms_env
    for v in 3 4 03; do
        fs_terms_check "$v" || fail "refused '$v'"
        assert_equal "$FS_TERMS_STATE" accepted
    done
}

@test "terms: missing, 0 or invalid acceptance never transmits (a new install)" {
    terms_env
    for v in "" 0 00 abc 1.5 -1 " 3"; do
        if fs_terms_check "$v"; then fail "allowed '$v'"; fi
        assert_equal "$FS_TERMS_STATE" missing
    done
    run fs_terms_message
    assert_output --partial "NOT TRANSMITTING"
}

@test "terms: an older accepted version keeps transmitting and asks for the new one" {
    terms_env
    for v in 1 2 02; do
        fs_terms_check "$v" || fail "refused '$v'"
        assert_equal "$FS_TERMS_STATE" outdated
    done
    run fs_terms_message
    refute_output --partial "NOT TRANSMITTING"
    assert_output --partial "still transmitting"
}

## STATUS

@test "status: servers from TARGET, including failover servers" {
    run fs_target_servers "--net-connector feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005 --other x"
    assert_output - <<'OUT'
feed.flightsurf.io 36004
feed.flightsurf.io 36005
OUT
    run fs_target_servers "--net-connector a.example,1234,beast_out,uuid=abc"
    assert_output "a.example 1234"
}

@test "status: message total is the last messages_valid (the total block)" {
    FS_RUN_DIR=$DIR
    run fs_messages_total
    assert_failure
    echo '{"last1min":{"messages_valid": 5},"total":{"messages_valid": 1234}}' >"$DIR/stats.json"
    run fs_messages_total
    assert_output 1234
}

@test "status: server connection from stats.prom, the input connector does not count" {
    FS_RUN_DIR=$DIR
    T="--net-connector feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005"
    run fs_server_connection "$T"
    assert_output unknown
    printf '%s\n' 'readsb_net_connector_status{host="127.0.0.1",port="30005"} 99' \
        'readsb_net_connector_status{host="feed.flightsurf.io",port="36004"} 0' >"$DIR/stats.prom"
    run fs_server_connection "$T"
    assert_failure
    assert_output disconnected
    echo 'readsb_net_connector_status{host="feed.flightsurf.io",port="36005"} 42' >>"$DIR/stats.prom"
    run fs_server_connection "$T"
    assert_success
    assert_output "connected feed.flightsurf.io:36005 42"
}

@test "status: message total prefers aircraft.json (every second)" {
    FS_RUN_DIR=$DIR
    echo '{"total":{"messages_valid": 10}}' >"$DIR/stats.json"
    echo '{"now":1.0,"messages":77,"aircraft":[{"hex":"4840d6","messages":5}]}' >"$DIR/aircraft.json"
    run fs_messages_total
    assert_output 77
}
