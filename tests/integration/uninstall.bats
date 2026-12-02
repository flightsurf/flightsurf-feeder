#!/usr/bin/env bats
# uninstall.sh keeps the UUID in place. Runs last: it removes the install,
# so teardown installs it again with prepare.sh.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

IPATH=/usr/local/share/flightsurf
CONFIG=/etc/default/flightsurf
UUID=11111111-2222-3333-4444-555555555555

setup() {
    bash /src/tests/integration/prepare.sh
    echo 'UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"' >"$CONFIG"
}

teardown() {
    bash /src/tests/integration/prepare.sh
}

@test "uninstall keeps the UUID file and its backups, removes the rest" {
    echo "old" >"$IPATH/flightsurf-uuid.invalid-20260101-000000"
    run bash "$IPATH/uninstall.sh"
    assert_success
    assert_output --partial "Your feeder UUID was kept in $IPATH/flightsurf-uuid"
    assert_equal "$(cat "$IPATH/flightsurf-uuid")" "$UUID"
    assert_equal "$(cat "$IPATH/flightsurf-uuid.invalid-20260101-000000")" old
    run ls -A "$IPATH"
    assert_output - <<'EOF'
flightsurf-uuid
flightsurf-uuid.invalid-20260101-000000
EOF
    [[ ! -e /lib/systemd/system/flightsurf-feed.service ]]
    run ls /tmp/flightsurf-uuid
    assert_failure
}

@test "uninstall keeps a UUID at the path set in UUID_FILE" {
    mv "$IPATH/flightsurf-uuid" "$IPATH/my-uuid"
    echo 'UUID_FILE="--uuid-file /usr/local/share/flightsurf/my-uuid"' >"$CONFIG"
    run bash "$IPATH/uninstall.sh"
    assert_success
    assert_equal "$(cat "$IPATH/my-uuid")" "$UUID"
    [[ ! -e $IPATH/feed-flightsurf ]]
}

@test "uninstall keeps a nested UUID and backups while removing unrelated files" {
    mkdir -p "$IPATH/data/identity"
    mv "$IPATH/flightsurf-uuid" "$IPATH/data/identity/custom-uuid"
    echo old >"$IPATH/data/identity/custom-uuid.invalid-old"
    echo 'UUID_FILE="--uuid-file /usr/local/share/flightsurf/data/identity/custom-uuid"' >"$CONFIG"
    run bash "$IPATH/uninstall.sh"
    assert_success
    assert_equal "$(cat "$IPATH/data/identity/custom-uuid")" "$UUID"
    assert_equal "$(cat "$IPATH/data/identity/custom-uuid.invalid-old")" old
    [[ ! -e $IPATH/feed-flightsurf && ! -e $IPATH/git ]]
    rm -rf "$IPATH/data"
}

@test "uninstall keeps an external UUID unchanged" {
    mkdir -p "$BATS_TEST_TMPDIR/identity"
    external="$BATS_TEST_TMPDIR/identity/uuid"
    mv "$IPATH/flightsurf-uuid" "$external"
    # The actual script runs as root; the UUID is outside the install tree.
    printf 'UUID_FILE="--uuid-file %s"\n' "$external" >"$CONFIG"
    run bash "$IPATH/uninstall.sh"
    assert_success
    assert_equal "$(cat "$external")" "$UUID"
    [[ ! -e $IPATH/feed-flightsurf && ! -e $IPATH/git ]]
}
