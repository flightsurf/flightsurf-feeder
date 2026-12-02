#!/usr/bin/env bats
# The signed APT repository, served at http://127.0.0.1:8080/apt, signed with
# a throwaway key (tests/packages/repo-prepare.sh), for the suite SUITE. Needs
# tests/packages/repo.sh.
# The tests run in order.

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

SOURCES=/etc/apt/sources.list.d/flightsurf.sources
KEYRING=/usr/share/keyrings/flightsurf-archive-keyring.gpg
: "${SUITE:?set SUITE to the suite under test}"

setup_file() {
    mkdir -p /srv
    ln -sfn /work/repo-good /srv/apt
    nohup python3 -m http.server 8080 --bind 127.0.0.1 --directory /srv >/tmp/http.log 2>&1 &
    echo $! >/tmp/http.pid
    for _ in $(seq 20); do
        python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/apt/dists/$SUITE/Release')" 2>/dev/null && break
        sleep 0.5
    done
}

teardown_file() {
    kill "$(cat /tmp/http.pid)" 2>/dev/null || true
}

serve() { ln -sfn "/work/repo-$1" /srv/apt; }

# update [fresh]: apt-get update; "fresh" forgets the lists fetched before,
# like a new client (else apt reuses lists whose signed hashes did not change).
update() {
    [[ ${1-} != fresh ]] || rm -rf /var/lib/apt/lists/*
    run apt-get update
    echo "$output"
}

@test "README bootstrap: key with fingerprint check, temporary source, flightsurf-repository" {
    # As in the README, with python instead of curl (not in the test image).
    python3 -c 'import urllib.request; urllib.request.urlretrieve("http://127.0.0.1:8080/apt/flightsurf-archive-keyring.gpg", "/usr/share/keyrings/flightsurf-archive-keyring.gpg")'
    run gpgv --keyring "$KEYRING" "/work/repo-good/dists/$SUITE/InRelease"
    assert_success
    assert_output --partial "$(tail -c 17 /work/repo-good/KEY-FINGERPRINT.txt | head -c 16)"
    echo "deb [signed-by=$KEYRING] http://127.0.0.1:8080/apt $SUITE main" >/etc/apt/sources.list.d/flightsurf-setup.list
    update
    assert_success
    run apt-get install -y flightsurf-repository
    assert_success
    rm /etc/apt/sources.list.d/flightsurf-setup.list
    update
    assert_success
    refute_output --partial "W: "
}

@test "the repository package installs the source and the key, nothing else" {
    run cat "$SOURCES"
    assert_output --partial "URIs: http://127.0.0.1:8080/apt"
    assert_output --partial "Suites: $SUITE"
    assert_output --partial "Signed-By: $KEYRING"
    run gpgv --keyring "$KEYRING" "/work/repo-good/dists/$SUITE/InRelease"
    assert_success
    assert_output --partial 'Good signature from "FlightSurf THROWAWAY test key'
    run dpkg-query -W -f='${Conffiles}\n' flightsurf-repository
    assert_output --partial "$SOURCES"
    run dpkg -L flightsurf-repository
    refute_output --partial "trusted.gpg"
}

@test "a correctly signed repository: apt update and install by name" {
    serve good
    update
    assert_success
    refute_output --partial "W: "
    run apt-get install -y flightsurf-feeder
    echo "$output"
    assert_success
    run dpkg-query -W -f='${Status}\n' flightsurf-feeder flightsurf-readsb flightsurf-mlat-client
    assert_output $'install ok installed\ninstall ok installed\ninstall ok installed'
    run apt-cache policy flightsurf-feeder
    assert_output --partial "http://127.0.0.1:8080/apt $SUITE/main"
}

@test "one pool, one index per suite: another suite's packages are not offered" {
    # repo-prepare.sh put a copy of flightsurf-feeder for another suite in the pool.
    other=$(cat /work/other-suffix)
    run find /work/repo-good/pool -name "flightsurf-feeder_*${other}_all.deb"
    refute_output ""
    run apt-cache madison flightsurf-feeder
    assert_equal "$(grep -c flightsurf-feeder <<<"$output")" 1
    refute_output --partial "$other"
    run dpkg-query -W -f='${Version}' flightsurf-feeder flightsurf-repository
    assert_output --regexp "~deb[0-9]+.*~deb[0-9]+"
}

@test "a repository signed with another key is rejected" {
    serve badsig
    update fresh
    assert_failure
    assert_output --regexp "NO_PUBKEY|not signed|invalid"
}

@test "an unsigned repository is rejected" {
    serve unsigned
    update fresh
    assert_failure
    assert_output --partial "is not signed"
}

@test "package lists changed after signing are rejected" {
    serve tampered
    update fresh
    assert_failure
    assert_output --regexp "Hash Sum mismatch|unexpected size"
}

@test "an upgrade from the repository; older versions stay published" {
    serve upgrade
    update fresh
    assert_success
    run apt-get install -y --only-upgrade flightsurf-feeder
    echo "$output"
    assert_success
    run dpkg-query -W -f='${Version}' flightsurf-feeder
    assert_output --partial "+repo1"
    run apt-cache madison flightsurf-feeder
    assert_equal "$(grep -c flightsurf-feeder <<<"$output")" 2
}
