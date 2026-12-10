#!/usr/bin/env bats
# install.sh (feed.sh) on Debian SUITE, against the signed test repository at
# http://127.0.0.1:8080/apt (throwaway key, tests/packages/repo-prepare.sh),
# in a fresh container without network. The pinned fingerprint is injected
# into copies of the script with sed. Needs tests/packages/repo.sh.
# The tests run in order.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

: "${SUITE:?set SUITE to the suite under test}"
export FS_APT_URL=http://127.0.0.1:8080/apt

setup_file() {
    mkdir -p /srv
    ln -sfn /work/repo-good /srv/apt
    nohup python3 -m http.server 8080 --bind 127.0.0.1 --directory /srv >/tmp/http.log 2>&1 &
    echo $! >/tmp/http.pid
    for _ in $(seq 20); do
        python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/apt/dists/$SUITE/Release')" 2>/dev/null && break
        sleep 0.5
    done
    install -m 0755 /src/tests/helpers/whiptail /usr/local/bin/whiptail
    sed 's/^FS_KEY_FINGERPRINT=".*"/FS_KEY_FINGERPRINT=""/' /src/install.sh >/tmp/install-empty.sh
    sed "s/^FS_KEY_FINGERPRINT=\".*\"/FS_KEY_FINGERPRINT=\"$(cat /work/repo-good/KEY-FINGERPRINT.txt)\"/" /src/install.sh >/tmp/install-good.sh
    sed 's/^FS_KEY_FINGERPRINT=".*"/FS_KEY_FINGERPRINT="0123456789ABCDEF0123456789ABCDEF01234567"/' /src/install.sh >/tmp/install-wrong.sh
    if cmp -s /tmp/install-empty.sh /tmp/install-good.sh; then echo 'fingerprint not injected' >&2; return 1; fi
    # The script install's repository: a local clone whose setup.sh only reports.
    rm -rf /tmp/fsrepo && mkdir /tmp/fsrepo
    # shellcheck disable=SC2016 # expanded by the stub
    printf '#!/bin/bash\necho "SCRIPT SETUP RAN in $PWD"\n' >/tmp/fsrepo/setup.sh
    git -C /tmp/fsrepo init -q -b main
    git -C /tmp/fsrepo add setup.sh
    git -C /tmp/fsrepo -c user.name=test -c user.email=test@invalid commit -qm test
}

teardown_file() {
    kill "$(cat /tmp/http.pid)" 2>/dev/null || true
}

setup() {
    export WHIPTAIL_ANSWERS="$BATS_TEST_TMPDIR/answers" WHIPTAIL_LOG="$BATS_TEST_TMPDIR/whiptail.log"
    export FS_INSTALL_REPO=file:///tmp/fsrepo
}

no_flightsurf_config() {
    [[ ! -e /etc/apt/sources.list.d/flightsurf.sources ]]
    [[ ! -e /usr/share/keyrings/flightsurf-archive-keyring.gpg ]]
    run dpkg-query -W -f='${Status}' flightsurf-repository
    refute_output --partial "ok installed"
}

@test "no fingerprint pinned yet: a supported system takes the script install" {
    run bash /tmp/install-empty.sh </dev/null
    echo "$output"
    assert_success
    assert_output --partial "not released yet: using the install script"
    assert_output --partial "SCRIPT SETUP RAN in /usr/local/share/flightsurf/git"
    no_flightsurf_config
    rm -rf /usr/local/share/flightsurf
}

@test "an unsupported system takes the script install" {
    printf 'PRETTY_NAME="Ubuntu 24.04 LTS"\nID=ubuntu\nVERSION_CODENAME=noble\n' >"$BATS_TEST_TMPDIR/os-release"
    FS_OS_RELEASE="$BATS_TEST_TMPDIR/os-release" run bash /tmp/install-good.sh </dev/null
    echo "$output"
    assert_success
    assert_output --partial "No FlightSurf packages for Ubuntu 24.04 LTS"
    assert_output --partial "SCRIPT SETUP RAN"
    no_flightsurf_config
    rm -rf /usr/local/share/flightsurf
}

@test "a key with another fingerprint: stops before any apt configuration" {
    run bash /tmp/install-wrong.sh </dev/null
    echo "$output"
    assert_failure
    assert_output --partial "does not match"
    assert_output --partial "nothing was changed"
    no_flightsurf_config
    run ls -A /etc/apt/sources.list.d
    assert_output ""
}

@test "HTTP to another host is refused" {
    FS_APT_URL=http://example.invalid/apt run bash /tmp/install-good.sh </dev/null
    assert_failure
    assert_output --partial "HTTPS only"
    no_flightsurf_config
}

@test "fresh install: flightsurf-repository, flightsurf-feeder, then the setup on the terminal" {
    printf '%s\n' esc >"$WHIPTAIL_ANSWERS"
    TERM=xterm run script -qec "stty rows 24 cols 80 && bash /tmp/install-good.sh" /dev/null
    echo "$output"
    rc=$status
    assert_output --partial "Installing the FlightSurf packages for debian $SUITE"
    assert_output --partial 'Progress: ['
    assert_output --regexp ' \[[#.]+\]'
    run dpkg-query -W -f='${Status}\n' flightsurf-repository flightsurf-feeder flightsurf-readsb flightsurf-mlat-client
    assert_output $'install ok installed\ninstall ok installed\ninstall ok installed\ninstall ok installed'
    run cat /etc/apt/sources.list.d/flightsurf.sources
    assert_output --partial "Suites: $SUITE"
    # The setup ran on the terminal, and its exit code is the installer's.
    [[ -s $WHIPTAIL_LOG ]]
    rm -f "$WHIPTAIL_ANSWERS.count"
    run script -qec "flightsurf-feeder setup" /dev/null
    assert_equal "$rc" "$status"
    # The temporary source and keyring are gone; apt uses the installed ones.
    run apt-get update
    assert_success
    refute_output --partial "W: "
}

@test "already installed, no terminal: upgrade, then the setup command to run" {
    run bash /tmp/install-good.sh </dev/null
    echo "$output"
    assert_success
    assert_output --partial "FlightSurf packages are installed: upgrading them."
    assert_output --partial "sudo flightsurf-feeder setup"
    refute_output --partial 'Progress: ['
    # Even with no fingerprint pinned, an installed host stays on the packages.
    run bash /tmp/install-empty.sh </dev/null
    assert_success
    assert_output --partial "upgrading them"
    refute_output --partial "SCRIPT SETUP RAN"
}
