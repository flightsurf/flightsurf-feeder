#!/usr/bin/env bats
# create-uuid.sh never replaces or overwrites an existing UUID silently.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

UUID_A=11111111-2222-3333-4444-555555555555
UUID_B=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee

setup() {
    DIR=$(mktemp -d)
    export FS_IPATH="$DIR/ipath" FS_BOOT_UUID="$DIR/boot-uuid" FLIGHTSURF_CONFIG="$DIR/cfg"
    SCRIPT="$BATS_TEST_DIRNAME/../../create-uuid.sh"
}

teardown() {
    rm -rf "$DIR"
}

@test "creates a UUID when there is none" {
    run bash "$SCRIPT"
    assert_success
    assert_output --partial "New UUID"
    [[ $(cat "$FS_IPATH/flightsurf-uuid") =~ ^[0-9a-f-]{36}$ ]]
    assert_equal "$(stat -c %a "$FS_IPATH/flightsurf-uuid")" 644
}

@test "--quiet creates the UUID without informational output" {
    run bash "$SCRIPT" --quiet
    assert_success
    assert_output ""
    [[ $(cat "$FS_IPATH/flightsurf-uuid") =~ ^[0-9a-f-]{36}$ ]]
}

@test "keeps an existing valid UUID" {
    mkdir -p "$FS_IPATH"
    echo "$UUID_A" >"$FS_IPATH/flightsurf-uuid"
    run bash "$SCRIPT"
    assert_success
    assert_output --partial "Using existing valid UUID ($UUID_A)"
    assert_equal "$(cat "$FS_IPATH/flightsurf-uuid")" "$UUID_A"
}

@test "an invalid UUID file is explained and not replaced" {
    mkdir -p "$FS_IPATH"
    echo "garbage" >"$FS_IPATH/flightsurf-uuid"
    run bash "$SCRIPT"
    assert_failure
    assert_output --partial "NOT replaced"
    assert_output --partial "--regenerate"
    assert_equal "$(cat "$FS_IPATH/flightsurf-uuid")" garbage
}

@test "--regenerate backs up an invalid file and creates a new UUID" {
    mkdir -p "$FS_IPATH"
    echo "garbage" >"$FS_IPATH/flightsurf-uuid"
    run bash "$SCRIPT" --regenerate
    assert_success
    assert_output --partial "New UUID"
    assert_equal "$(cat "$FS_IPATH"/flightsurf-uuid.invalid-*)" garbage
}

@test "--regenerate never replaces a valid UUID" {
    mkdir -p "$FS_IPATH"
    echo "$UUID_A" >"$FS_IPATH/flightsurf-uuid"
    run bash "$SCRIPT" --regenerate
    assert_success
    assert_equal "$(cat "$FS_IPATH/flightsurf-uuid")" "$UUID_A"
}

@test "moves the old /boot UUID when there is no current one, and says so" {
    echo "$UUID_A" >"$FS_BOOT_UUID"
    run bash "$SCRIPT"
    assert_success
    assert_output --partial "Moving your existing UUID"
    assert_equal "$(cat "$FS_IPATH/flightsurf-uuid")" "$UUID_A"
}

@test "two different UUIDs: neither is touched, the user is told" {
    mkdir -p "$FS_IPATH"
    echo "$UUID_A" >"$FS_IPATH/flightsurf-uuid"
    echo "$UUID_B" >"$FS_BOOT_UUID"
    run bash "$SCRIPT"
    assert_success
    assert_output --partial "two different UUID files"
    assert_equal "$(cat "$FS_IPATH/flightsurf-uuid")" "$UUID_A"
    assert_equal "$(cat "$FS_BOOT_UUID")" "$UUID_B"
}

@test "uses the UUID path from UUID_FILE in the config" {
    echo "UUID_FILE=\"--uuid-file $DIR/data/custom-uuid\"" >"$FLIGHTSURF_CONFIG"
    mkdir -p "$DIR/data"
    echo "$UUID_B" >"$DIR/data/custom-uuid"
    run bash "$SCRIPT"
    assert_success
    assert_output --partial "Using existing valid UUID ($UUID_B) from $DIR/data/custom-uuid"
    [[ ! -e $FS_IPATH/flightsurf-uuid ]]
}

@test "creates the UUID at the configured path when there is none" {
    echo "UUID_FILE=\"--uuid-file $DIR/data/custom-uuid\"" >"$FLIGHTSURF_CONFIG"
    run bash "$SCRIPT"
    assert_success
    [[ $(cat "$DIR/data/custom-uuid") =~ ^[0-9a-f-]{36}$ ]]
    [[ ! -e $FS_IPATH/flightsurf-uuid ]]
}

@test "show-uuid.sh shows the UUID from the configured path" {
    echo "UUID_FILE=\"--uuid-file $DIR/custom-uuid\"" >"$FLIGHTSURF_CONFIG"
    echo "$UUID_B" >"$DIR/custom-uuid"
    run bash "$BATS_TEST_DIRNAME/../../scripts/show-uuid.sh"
    assert_success
    assert_output --partial "YOUR FEEDER UUID"
    assert_output --partial "$UUID_B"
    assert_output --partial "https://flightsurf.io/feeders"
}
