#!/usr/bin/env bats
# Fedora: the RPMs from the signed DNF repository at http://127.0.0.1:8080/rpm
# (throwaway key, tests/packages/rpm-prepare.sh), with the real readsb against
# a local Beast source and a local stand-in server. Needs tests/packages/rpm.sh.
# The tests run in order. Plain bats (no assert library on Fedora).

CONFIG=/etc/flightsurf/feeder.conf
UUID_FILE=/var/lib/flightsurf/flightsurf-uuid
FEED=flightsurf-feed
MLAT=flightsurf-mlat
READSB=/usr/lib/flightsurf-readsb/readsb

setup_file() {
    mkdir -p /srv
    ln -sfn /work/rpm-good /srv/rpm
    nohup python3 -m http.server 8080 --bind 127.0.0.1 --directory /srv >/tmp/http.log 2>&1 &
    echo $! >/tmp/http.pid
    cat >/tmp/beast-source.sh <<'EOF'
#!/bin/bash
while :; do
    printf '\032\063\000\000\000\000\000\001\200\215\110\100\326\040\054\303\161\303\054\340\127\140\230'
    sleep 0.1
done
EOF
    printf '#!/bin/bash\ncat >>/tmp/server.bin\n' >/tmp/server-sink.sh
    chmod 0755 /tmp/beast-source.sh /tmp/server-sink.sh
    systemd-run --quiet --unit fake-decoder socat TCP-LISTEN:30005,fork,reuseaddr,bind=127.0.0.1 EXEC:/tmp/beast-source.sh
    systemd-run --quiet --unit fake-server socat -u TCP-LISTEN:36004,fork,reuseaddr,bind=127.0.0.1 EXEC:/tmp/server-sink.sh
    install -m 0755 /src/tests/helpers/whiptail /usr/local/bin/whiptail
    for _ in $(seq 20); do
        python3 -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:8080/rpm/RPM-GPG-KEY-flightsurf")' 2>/dev/null && break
        sleep 0.5
    done
}

teardown_file() {
    kill "$(cat /tmp/http.pid)" 2>/dev/null || true
}

setup() {
    export WHIPTAIL_ANSWERS="$BATS_TEST_TMPDIR/answers" WHIPTAIL_LOG="$BATS_TEST_TMPDIR/whiptail.log"
    export FLIGHTSURF_ACTIVATE_WAIT=3 FLIGHTSURF_STATUS_WINDOW=12 FLIGHTSURF_STATUS_FIRST_WAIT=20
}

serve() {
    ln -sfn "/work/rpm-$1" /srv/rpm
    dnf -q clean all >/dev/null 2>&1 || true
}
# refute CMD...: fails when CMD succeeds ("! CMD" does not fail a bats test).
refute() { if "$@"; then echo "unexpected success: $*"; return 1; fi; }
has() { grep -qF -- "$1" <<<"$output" || { echo "missing: $1"; false; }; }
feed_runs() { pgrep -f "$READSB" >/dev/null; }
# shellcheck source=/dev/null
value() { (unset USER; source "$CONFIG"; eval "printf '%s' \"\${$1}\""); }

@test "flightsurf-repository, then install by name with package and metadata signatures checked" {
    # As in the README: import the key (after checking its fingerprint), then
    # the signed flightsurf-repository from the repository.
    rpm --import http://127.0.0.1:8080/rpm/RPM-GPG-KEY-flightsurf
    run rpm -i /work/rpm-good/fedora/*/"$(uname -m)"/flightsurf-repository-*.rpm
    echo "$output"
    [[ $status -eq 0 ]]
    grep -q '^repo_gpgcheck=1' /etc/yum.repos.d/flightsurf.repo
    grep -q '^gpgcheck=1' /etc/yum.repos.d/flightsurf.repo
    run dnf -y --disablerepo='*' --enablerepo=flightsurf install flightsurf-feeder
    echo "$output"
    [[ $status -eq 0 ]]
    [[ $output == *"flightsurf-feeder is installed. Next: sudo flightsurf-feeder setup"* ]]
    rpm -q flightsurf-feeder flightsurf-readsb flightsurf-mlat-client
    run rpm -q --qf '%{SIGPGP:pgpsig}%{RSAHEADER:pgpsig}\n' flightsurf-feeder
    echo "$output"
    [[ $output == *"Key ID"* ]]
}

@test "install sends nothing: no service enabled or started, no UUID" {
    [[ $(systemctl is-enabled "$FEED") == disabled ]]
    [[ $(systemctl is-enabled "$MLAT") == disabled ]]
    refute systemctl is-active --quiet "$FEED"
    refute feed_runs
    [[ ! -e $UUID_FILE ]]
    [[ $(value TERMS_ACCEPTED) == 0 ]]
    run bash -c "rpm -ql flightsurf-feeder flightsurf-readsb flightsurf-mlat-client | grep -c '^/usr/local'"
    [[ $output == 0 ]]
    run /usr/lib/flightsurf-mlat-client/mlat-client --help
    echo "$output"
    [[ $status -eq 0 ]]
}

@test "setup: accepts the terms, starts feeding and reports the four results" {
    sed -i 's|^TARGET=.*|TARGET="--net-connector 127.0.0.1,36004,beast_reduce_plus_out"|' "$CONFIG"
    printf '%s\n' yes no ok input:51.50000 input:-0.10000 yes >"$WHIPTAIL_ANSWERS"
    run flightsurf-feeder setup
    echo "$output"
    [[ $status -eq 0 ]]
    [[ $(value TERMS_ACCEPTED) == 1 ]]
    [[ -s $UUID_FILE ]]
    [[ $(systemctl is-enabled "$FEED") == enabled ]]
    feed_runs
    has "Receiver data          Detected"
    has "FlightSurf connection  Connected to 127.0.0.1:36004"
    has "Server receipt         Unconfirmed: claim your feeder to check"
    has "YOUR FEEDER UUID"
    [[ $output != *"New UUID"* ]]
}

@test "upgrade from the repository: settings, UUID and service state kept" {
    systemctl mask "$MLAT"
    sum=$(sha256sum "$CONFIG" "$UUID_FILE")
    pid=$(systemctl show -p MainPID --value "$FEED")
    serve upgrade
    run dnf -y --disablerepo='*' --enablerepo=flightsurf upgrade flightsurf-feeder
    echo "$output"
    [[ $status -eq 0 ]]
    [[ $(rpm -q --qf '%{VERSION}' flightsurf-feeder) == "$(source /src/packaging/pins.env && echo "${FEEDER_VERSION%-*}").1" ]]
    [[ $(sha256sum "$CONFIG" "$UUID_FILE") == "$sum" ]]
    [[ $(systemctl is-enabled "$MLAT") == masked ]]
    systemctl is-active --quiet "$FEED"
    [[ $(systemctl show -p MainPID --value "$FEED") != "$pid" ]]
    systemctl unmask "$MLAT"
}

@test "remove: stops sending, keeps settings and UUID" {
    uuid=$(cat "$UUID_FILE")
    run dnf -y remove flightsurf-feeder
    echo "$output"
    [[ $status -eq 0 ]]
    sleep 1
    refute feed_runs
    [[ $(cat "$UUID_FILE") == "$uuid" ]]
    [[ $(value TERMS_ACCEPTED) == 1 ]]
}

@test "repository metadata signed with another key is rejected" {
    serve badsig
    run dnf -y --disablerepo='*' --enablerepo=flightsurf makecache
    echo "$output"
    [[ $status -ne 0 ]]
    grep -qiE "signature|gpg|key" <<<"$output"
}

@test "unsigned repository metadata is rejected" {
    serve unsigned
    run dnf -y --disablerepo='*' --enablerepo=flightsurf makecache
    echo "$output"
    [[ $status -ne 0 ]]
    grep -qiE "repomd.xml.asc|signature|gpg" <<<"$output"
}

@test "a package signed with another key is rejected" {
    serve badpkg
    run dnf -y --disablerepo='*' --enablerepo=flightsurf install flightsurf-feeder
    echo "$output"
    [[ $status -ne 0 ]]
    grep -qiE "signature|gpg|key" <<<"$output"
    refute rpm -q flightsurf-feeder
}

@test "the correctly signed repository works again (control)" {
    serve good
    run dnf -y --disablerepo='*' --enablerepo=flightsurf install flightsurf-feeder
    echo "$output"
    [[ $status -eq 0 ]]
}
