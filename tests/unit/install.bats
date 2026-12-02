#!/usr/bin/env bats
# install.sh (feed.sh): system detection and the key fingerprint check.
load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

setup_file() {
    # Throwaway keys, made once for this file.
    export GNUPGHOME="$BATS_FILE_TMPDIR/gnupg"
    mkdir -m 0700 "$GNUPGHOME"
    local name
    for name in good rogue; do
        gpg --batch --pinentry-mode loopback --passphrase '' \
            --quick-gen-key "$name THROWAWAY <$name@invalid>" ed25519 sign 1d >/dev/null 2>&1
        gpg --batch --export "$name@invalid" >"$BATS_FILE_TMPDIR/$name.gpg"
        gpg --batch --armor --export "$name@invalid" >"$BATS_FILE_TMPDIR/$name.asc"
        gpg --batch --with-colons --list-keys "$name@invalid" | awk -F: '/^fpr/ { print $10; exit }' >"$BATS_FILE_TMPDIR/$name.fpr"
    done
}

setup() {
    # Everything but the last line (main "$@").
    # shellcheck source=/dev/null
    source <(sed '$d' "$BATS_TEST_DIRNAME/../../install.sh")
}

# os ID CODENAME VERSION_ID: an os-release file.
os() {
    printf 'PRETTY_NAME="%s"\nID=%s\nVERSION_CODENAME=%s\nVERSION_ID="%s"\n' "$1 $3" "$1" "$2" "$3" >"$BATS_TEST_TMPDIR/os-release"
    echo "$BATS_TEST_TMPDIR/os-release"
}

@test "the last line runs main" {
    assert_equal "$(tail -n 1 "$BATS_TEST_DIRNAME/../../install.sh")" 'main "$@"'
}

@test "the pinned fingerprint is a full 40-character fingerprint" {
    [[ $FS_KEY_FINGERPRINT =~ ^[0-9A-F]{40}$ ]]
}

@test "detect: Debian and Raspberry Pi OS trixie / bookworm on amd64, arm64, armhf" {
    run fs_detect "$(os debian trixie 13)" amd64
    assert_output "debian trixie amd64"
    run fs_detect "$(os debian bookworm 12)" arm64
    assert_output "debian bookworm arm64"
    run fs_detect "$(os raspbian trixie 13)" armhf
    assert_output "debian trixie armhf"
    run fs_detect "$(os debian bookworm 12)" armhf
    assert_output "debian bookworm armhf"
}

@test "detect: Fedora 45 / 44 on x86_64, aarch64" {
    run fs_detect "$(os fedora '' 45)" x86_64
    assert_output "fedora 45 x86_64"
    run fs_detect "$(os fedora '' 44)" aarch64
    assert_output "fedora 44 aarch64"
}

@test "detect: other systems, releases and architectures are unsupported" {
    run fs_detect "$(os debian bullseye 11)" amd64
    assert_output "unsupported debian_11 amd64"
    run fs_detect "$(os debian forky '')" amd64
    assert_output --regexp '^unsupported '
    run fs_detect "$(os debian trixie 13)" i386
    assert_output "unsupported debian_13 i386"
    run fs_detect "$(os ubuntu noble 24.04)" amd64
    assert_output "unsupported ubuntu_24.04 amd64"
    run fs_detect "$(os fedora '' 43)" x86_64
    assert_output --regexp '^unsupported '
    run fs_detect "$(os fedora '' 45)" armv7hl
    assert_output --regexp '^unsupported '
    run fs_detect "$BATS_TEST_TMPDIR/missing" amd64
    assert_output "unsupported unknown amd64"
}

@test "key: the pinned fingerprint matches, binary and armored, any case" {
    run fs_check_key "$BATS_FILE_TMPDIR/good.gpg" "$(cat "$BATS_FILE_TMPDIR/good.fpr")"
    assert_success
    run fs_check_key "$BATS_FILE_TMPDIR/good.asc" "$(tr A-F a-f <"$BATS_FILE_TMPDIR/good.fpr")"
    assert_success
}

@test "key: another key, an extra key, no key and an empty pin are refused" {
    run fs_check_key "$BATS_FILE_TMPDIR/rogue.gpg" "$(cat "$BATS_FILE_TMPDIR/good.fpr")"
    assert_failure
    assert_output --partial "does not match"
    cat "$BATS_FILE_TMPDIR/good.gpg" "$BATS_FILE_TMPDIR/rogue.gpg" >"$BATS_TEST_TMPDIR/both.gpg"
    run fs_check_key "$BATS_TEST_TMPDIR/both.gpg" "$(cat "$BATS_FILE_TMPDIR/good.fpr")"
    assert_failure
    echo garbage >"$BATS_TEST_TMPDIR/none.gpg"
    run fs_check_key "$BATS_TEST_TMPDIR/none.gpg" "$(cat "$BATS_FILE_TMPDIR/good.fpr")"
    assert_failure
    run fs_check_key "$BATS_FILE_TMPDIR/good.gpg" ""
    assert_failure
    assert_output --partial "no fingerprint pinned"
}

@test "URLs: HTTPS only, plain HTTP only to this machine" {
    run fs_check_url https://flightsurf.github.io/flightsurf-feeder/apt
    assert_success
    run fs_check_url http://127.0.0.1:8080/apt
    assert_success
    run fs_check_url http://flightsurf.github.io/flightsurf-feeder/apt
    assert_failure
    run fs_check_url http://127.0.0.1.evil.example/apt
    assert_failure
}
