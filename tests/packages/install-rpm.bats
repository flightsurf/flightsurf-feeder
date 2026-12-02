#!/usr/bin/env bats
# install.sh (feed.sh) on Fedora, against the signed test repository at
# http://127.0.0.1:8080/rpm (throwaway key, tests/packages/rpm-prepare.sh), in
# a fresh container without network. The pinned fingerprint is injected into
# copies of the script with sed. Needs tests/packages/rpm.sh. The tests run in
# order. Plain bats (no assert library on Fedora).

export FS_RPM_URL=http://127.0.0.1:8080/rpm

setup_file() {
    mkdir -p /srv
    ln -sfn /work/rpm-good /srv/rpm
    nohup python3 -m http.server 8080 --bind 127.0.0.1 --directory /srv >/tmp/http.log 2>&1 &
    echo $! >/tmp/http.pid
    for _ in $(seq 20); do
        python3 -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:8080/rpm/RPM-GPG-KEY-flightsurf")' 2>/dev/null && break
        sleep 0.5
    done
    # No network: only the test repository.
    local repo
    for repo in /etc/yum.repos.d/*.repo /usr/share/dnf5/repos.d/*.repo; do
        [[ ! -e $repo ]] || sed -i 's/^enabled=1/enabled=0/' "$repo"
    done
    local fpr
    fpr=$(GNUPGHOME=$(mktemp -d) gpg --batch --show-keys --with-colons /work/test-key.asc | awk -F: '/^fpr/ { print $10; exit }')
    sed "s/^FS_KEY_FINGERPRINT=\".*\"/FS_KEY_FINGERPRINT=\"$fpr\"/" /src/install.sh >/tmp/install-good.sh
    sed 's/^FS_KEY_FINGERPRINT=".*"/FS_KEY_FINGERPRINT="0123456789ABCDEF0123456789ABCDEF01234567"/' /src/install.sh >/tmp/install-wrong.sh
    grep -q "^FS_KEY_FINGERPRINT=\"$fpr\"" /tmp/install-good.sh
}

teardown_file() {
    kill "$(cat /tmp/http.pid)" 2>/dev/null || true
}

has() { grep -qF -- "$1" <<<"$output" || { echo "missing: $1"; false; }; }

@test "a key with another fingerprint: stops before any dnf configuration" {
    run bash /tmp/install-wrong.sh </dev/null
    echo "$output"
    [[ $status -ne 0 ]]
    has "nothing was changed"
    [[ ! -e /etc/yum.repos.d/flightsurf.repo ]]
    if rpm -q gpg-pubkey --qf '%{SUMMARY}\n' | grep -q THROWAWAY; then false; fi
}

@test "fresh install, no terminal: flightsurf-repository, flightsurf-feeder, then the setup command" {
    run bash /tmp/install-good.sh </dev/null
    echo "$output"
    [[ $status -eq 0 ]]
    has "Installing the FlightSurf packages for fedora $(rpm -E %fedora)"
    has "sudo flightsurf-feeder setup"
    rpm -q flightsurf-repository flightsurf-feeder flightsurf-readsb flightsurf-mlat-client
    grep -q '^repo_gpgcheck=1' /etc/yum.repos.d/flightsurf.repo
}

@test "already installed: upgrade, then the setup command" {
    run bash /tmp/install-good.sh </dev/null
    echo "$output"
    [[ $status -eq 0 ]]
    has "FlightSurf packages are installed: upgrading them."
    has "sudo flightsurf-feeder setup"
}
