#!/usr/bin/env bats
# Migration retries and guards, isolated from the host's package/service state.
load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

setup() {
    DIR=$(mktemp -d)
    export FS_PACKAGE_LIBDIR="$BATS_TEST_DIRNAME/../.."
    export FS_LEGACY_IPATH="$DIR/legacy" FS_LEGACY_CONFIG="$DIR/legacy.conf"
    export FS_STATE_DIR="$DIR/state" FS_UUID_DEFAULT="$DIR/state/uuid"
    export FLIGHTSURF_CONFIG="$DIR/config" FS_DEFAULT_CONFIG="$DIR/default"
    export PATH="$DIR/bin:$PATH"
    mkdir -p "$DIR/bin" "$FS_LEGACY_IPATH/git" "$FS_STATE_DIR"
    for fixture in "$FS_PACKAGE_LIBDIR"/tests/fixtures/legacy/*.sh.txt; do
        cp "$fixture" "$FS_LEGACY_IPATH/git/$(basename "${fixture%.txt}")"
    done
    cp "$FS_PACKAGE_LIBDIR/tests/fixtures/legacy/uninstall.sh.txt" "$FS_LEGACY_IPATH/uninstall.sh"
    echo '11111111-2222-3333-4444-555555555555' >"$FS_LEGACY_IPATH/flightsurf-uuid"
    printf 'USER="alice"\nLATITUDE="51"\nLONGITUDE="1"\n' >"$FS_LEGACY_CONFIG"
    printf 'UUID_FILE="--uuid-file %s/flightsurf-uuid"\n' "$FS_LEGACY_IPATH" >>"$FS_LEGACY_CONFIG"
    echo '# default' >"$FS_DEFAULT_CONFIG"
    cp "$FS_DEFAULT_CONFIG" "$FLIGHTSURF_CONFIG"
    printf '#!/bin/sh\necho "install ok installed"\n' >"$DIR/bin/dpkg-query"
    printf '#!/bin/sh\nexit 1\n' >"$DIR/bin/rpm"
    chmod +x "$DIR/bin/"*
}

teardown() { rm -rf "$DIR"; }

migrate() { run bash "$FS_PACKAGE_LIBDIR/packaging/feeder/migrate.sh"; }

@test "migration guards actual pre-branch entry scripts and preserves their bytes" {
    migrate
    assert_success
    for name in install.sh setup.sh update.sh uninstall.sh; do
        cmp "$FS_PACKAGE_LIBDIR/tests/fixtures/legacy/$name.txt" "$FS_LEGACY_IPATH/git/$name.pre-package"
        run bash "$FS_LEGACY_IPATH/git/$name"
        assert_failure
        assert_output --partial 'managed by the flightsurf-feeder package'
    done
    run bash "$FS_LEGACY_IPATH/uninstall.sh"
    assert_failure
    assert_output --partial 'managed by the flightsurf-feeder package'
    cmp "$FS_LEGACY_IPATH/flightsurf-uuid" "$FS_UUID_DEFAULT"
    [[ -f $FS_STATE_DIR/migrated-from-script && -f $FS_STATE_DIR/setup-done ]]
}

@test "UUID copy failure leaves migration retryable with the package UUID path" {
    cat >"$DIR/bin/cp" <<'SH'
#!/bin/bash
[[ ${*: -1} != "$FS_UUID_DEFAULT" ]] || exit 1
exec /bin/cp "$@"
SH
    chmod +x "$DIR/bin/cp"
    migrate
    assert_failure
    [[ ! -e $FS_STATE_DIR/migrated-from-script && ! -e $FS_STATE_DIR/setup-done ]]
    cmp "$FLIGHTSURF_CONFIG" "$FS_DEFAULT_CONFIG"
    rm "$DIR/bin/cp"
    migrate
    assert_success
    cmp "$FS_LEGACY_IPATH/flightsurf-uuid" "$FS_UUID_DEFAULT"
    run grep -F "UUID_FILE=\"--uuid-file $FS_UUID_DEFAULT\"" "$FLIGHTSURF_CONFIG"
    assert_success
}

@test "config save failure leaves migration retryable and reuses the copied UUID" {
    cat >"$DIR/bin/mv" <<'SH'
#!/bin/bash
[[ ${*: -1} != "$FLIGHTSURF_CONFIG" ]] || exit 1
exec /bin/mv "$@"
SH
    chmod +x "$DIR/bin/mv"
    migrate
    assert_failure
    [[ ! -e $FS_STATE_DIR/migrated-from-script && ! -e $FS_STATE_DIR/setup-done ]]
    cmp "$FLIGHTSURF_CONFIG" "$FS_DEFAULT_CONFIG"
    uuid_sum=$(sha256sum "$FS_UUID_DEFAULT")
    rm "$DIR/bin/mv"
    migrate
    assert_success
    assert_equal "$(sha256sum "$FS_UUID_DEFAULT")" "$uuid_sum"
    run grep -F 'USER="alice"' "$FLIGHTSURF_CONFIG"
    assert_success
}

@test "partial entry guard failure retries without replacing original backups" {
    mkdir "$FS_LEGACY_IPATH/git/setup.sh.pre-package"
    migrate
    assert_failure
    [[ ! -e $FS_STATE_DIR/migrated-from-script && ! -e $FS_STATE_DIR/setup-done ]]
    cmp "$FS_PACKAGE_LIBDIR/tests/fixtures/legacy/install.sh.txt" "$FS_LEGACY_IPATH/git/install.sh.pre-package"
    rmdir "$FS_LEGACY_IPATH/git/setup.sh.pre-package"
    migrate
    assert_success
    cmp "$FS_PACKAGE_LIBDIR/tests/fixtures/legacy/install.sh.txt" "$FS_LEGACY_IPATH/git/install.sh.pre-package"
}

@test "guard runs the preserved entry point with arguments once package is absent" {
    # shellcheck disable=SC2016 # expansion belongs to the saved entry script
    printf '#!/bin/bash\nprintf "recovery: %%s\\n" "$1"\n' >"$FS_LEGACY_IPATH/git/setup.sh"
    migrate
    assert_success
    printf '#!/bin/sh\nexit 1\n' >"$DIR/bin/dpkg-query"
    run bash "$FS_LEGACY_IPATH/git/setup.sh" --configure-only
    assert_success
    assert_output 'recovery: --configure-only'
}

@test "failed legacy backup is removed so entry protection can be retried" {
    cat >"$DIR/bin/cp" <<'SH'
#!/bin/bash
if [[ ${*: -1} == *.pre-package ]]; then
    echo partial >"${*: -1}"
    exit 1
fi
exec /bin/cp "$@"
SH
    chmod +x "$DIR/bin/cp"
    migrate
    assert_failure
    [[ ! -e $FS_STATE_DIR/migrated-from-script && ! -e $FS_STATE_DIR/setup-done ]]
    [[ ! -e $FS_LEGACY_IPATH/uninstall.sh.pre-package ]]
    cmp "$FS_PACKAGE_LIBDIR/tests/fixtures/legacy/uninstall.sh.txt" "$FS_LEGACY_IPATH/uninstall.sh"
    rm "$DIR/bin/cp"
    migrate
    assert_success
}
