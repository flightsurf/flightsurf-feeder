#!/usr/bin/env bats
# Debian package lifecycle in a systemd container, with the real readsb and
# mlat-client builds: install (sends nothing), setup, upgrade, remove,
# reinstall, purge, and migration from a script install. The tests run in
# order and build on each other. The container has no network: a local
# Beast source stands in for the decoder and a local listener for the
# FlightSurf server (TARGET points to it).
# Needs: tests/packages/run.sh (it installs the dependencies and sets DEBS).

load /usr/lib/bats/bats-support/load.bash
load /usr/lib/bats/bats-assert/load.bash

CONFIG=/etc/flightsurf/feeder.conf
STATE=/var/lib/flightsurf
UUID_FILE=$STATE/flightsurf-uuid
FEED=flightsurf-feed
MLAT=flightsurf-mlat
READSB=/usr/lib/flightsurf-readsb/readsb
LOCAL_TARGET="--net-connector 127.0.0.1,36004,beast_reduce_plus_out"

setup_file() {
    # A valid DF17 message in Beast format, ten times a second, per client.
    cat >/tmp/beast-source.sh <<'EOF'
#!/bin/bash
while :; do
    printf '\032\063\000\000\000\000\000\001\200\215\110\100\326\040\054\303\161\303\054\340\127\140\230'
    sleep 0.1
done
EOF
    chmod 0755 /tmp/beast-source.sh
    systemctl is-active --quiet fake-decoder || systemd-run --quiet --unit fake-decoder \
        socat TCP-LISTEN:30005,fork,reuseaddr,bind=127.0.0.1 EXEC:/tmp/beast-source.sh
    # The server keeps what it receives.
    printf '#!/bin/bash\ncat >>/tmp/server.bin\n' >/tmp/server-sink.sh
    chmod 0755 /tmp/server-sink.sh
    systemctl is-active --quiet fake-server || systemd-run --quiet --unit fake-server \
        socat -u TCP-LISTEN:36004,fork,reuseaddr,bind=127.0.0.1 EXEC:/tmp/server-sink.sh
    install -m 0755 /src/tests/helpers/whiptail /usr/local/bin/whiptail
    # The upgrade: the same feeder package with a higher version.
    local deb dir=/tmp/feeder-v2
    deb=$(ls "$DEBS"/flightsurf-feeder_*_all.deb)
    rm -rf "$dir" && dpkg-deb -R "$deb" "$dir"
    sed -i 's/^Version: .*/&+upgrade1/' "$dir/DEBIAN/control"
    dpkg-deb -b "$dir" /tmp/flightsurf-feeder-v2.deb >/dev/null
}

setup() {
    export WHIPTAIL_ANSWERS="$BATS_TEST_TMPDIR/answers" WHIPTAIL_LOG="$BATS_TEST_TMPDIR/whiptail.log"
    export FLIGHTSURF_ACTIVATE_WAIT=3 FLIGHTSURF_STATUS_WINDOW=12 FLIGHTSURF_STATUS_FIRST_WAIT=20
}

answers() {
    printf '%s\n' "$@" >"$WHIPTAIL_ANSWERS"
    rm -f "$WHIPTAIL_ANSWERS.count"
}

install_all() {
    run dpkg -i "$DEBS"/flightsurf-*.deb
    echo "$output"
    assert_success
}

# No "^": under QEMU the emulator comes first in the command line.
feed_runs() { pgrep -f "$READSB" >/dev/null; }
# shellcheck source=/dev/null
value() { (unset USER; source "$CONFIG"; eval "printf '%s' \"\${$1}\""); }

@test "install: nothing is enabled, started or sent; no UUID yet" {
    install_all
    assert_output --partial "flightsurf-feeder is installed. Next: sudo flightsurf-feeder setup"
    systemctl unmask "$MLAT" &>/dev/null || true
    assert_equal "$(systemctl is-enabled "$FEED")" disabled
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    run systemctl is-active "$FEED" "$MLAT"
    assert_output $'inactive\ninactive'
    if feed_runs; then fail "readsb runs after install"; fi
    [[ ! -e $UUID_FILE ]]
    [[ ! -s /tmp/server.bin ]]
    assert_equal "$(value TERMS_ACCEPTED)" 0
}

@test "install: paths follow the packaging plan, the config is a conffile" {
    run dpkg-query -W -f='${Conffiles}\n' flightsurf-feeder
    assert_output --partial "$CONFIG"
    run bash -c "dpkg -L flightsurf-feeder flightsurf-readsb flightsurf-mlat-client | grep -c '^/usr/local'"
    assert_output 0
    [[ -x /usr/sbin/flightsurf-feeder && -x $READSB ]]
    for pkg in flightsurf-readsb flightsurf-mlat-client flightsurf-feeder; do
        [[ -s /usr/share/doc/$pkg/copyright ]]
    done
    grep -q "commit" /usr/share/doc/flightsurf-readsb/SOURCE
    grep -q "GNU General Public License" /usr/share/doc/flightsurf-mlat-client/copyright
}

@test "install: the readsb and mlat-client builds run" {
    run "$READSB" --version
    assert_output --partial "readsb"
    run /usr/lib/flightsurf-mlat-client/mlat-client --help
    assert_success
    assert_output --partial "--input-connect"
}

@test "setup: accepts the terms, starts feeding and reports the four results" {
    sed -i "s|^TARGET=.*|TARGET=\"$LOCAL_TARGET\"|" "$CONFIG"
    answers yes no ok input:51.50000 input:-0.10000 yes
    run flightsurf-feeder setup
    echo "$output"
    cat "$WHIPTAIL_LOG"
    assert_success
    assert_equal "$(value TERMS_ACCEPTED)" 1
    assert_equal "$(value LATITUDE)" 51.50000
    [[ -s $UUID_FILE ]]
    assert_equal "$(systemctl is-enabled "$FEED")" enabled
    assert_equal "$(systemctl is-enabled "$MLAT")" disabled
    systemctl is-active --quiet "$FEED"
    feed_runs
    assert_output --partial "Feed service           Running"
    assert_output --partial "Receiver data          Detected"
    assert_output --partial "FlightSurf connection  Connected to 127.0.0.1:36004"
    assert_output --partial "Server receipt         Unconfirmed: claim your feeder to check"
    # The script install's result screen; UUID creation itself stays quiet.
    assert_output --partial "SETUP COMPLETE"
    assert_output --partial "YOUR FEEDER UUID"
    assert_output --partial "sudo flightsurf-feeder status"
    refute_output --partial "New UUID"
    [[ -s /tmp/server.bin ]]
    run flightsurf-feeder show-uuid
    assert_output --partial "$(tr -d '[:space:]' <"$UUID_FILE")"
}

@test "upgrade: keeps the config, the UUID and the service state; running services restart" {
    systemctl mask "$MLAT"
    sum=$(sha256sum "$CONFIG" "$UUID_FILE")
    pid=$(systemctl show -p MainPID --value "$FEED")
    run dpkg -i /tmp/flightsurf-feeder-v2.deb
    echo "$output"
    assert_success
    assert_equal "$(sha256sum "$CONFIG" "$UUID_FILE")" "$sum"
    assert_equal "$(systemctl is-enabled "$MLAT")" masked
    assert_equal "$(systemctl is-enabled "$FEED")" enabled
    systemctl is-active --quiet "$FEED"
    [[ $(systemctl show -p MainPID --value "$FEED") != "$pid" ]]
    systemctl unmask "$MLAT"
}

@test "upgrade: a stopped, disabled feed stays stopped" {
    systemctl disable --now "$FEED"
    run dpkg -i /tmp/flightsurf-feeder-v2.deb
    assert_success
    assert_equal "$(systemctl is-enabled "$FEED")" disabled
    if systemctl is-active --quiet "$FEED"; then fail "started by the upgrade"; fi
    systemctl enable --now "$FEED"
}

@test "remove: stops everything, keeps settings and UUID" {
    uuid=$(cat "$UUID_FILE")
    run apt-get remove -y flightsurf-feeder
    assert_success
    sleep 1
    if feed_runs; then fail "readsb still runs"; fi
    if pgrep -f flightsurf-mlat.sh >/dev/null; then fail "MLAT wrapper still runs"; fi
    [[ ! -e /lib/systemd/system/$FEED.service ]]
    assert_equal "$(cat "$UUID_FILE")" "$uuid"
    assert_equal "$(value TERMS_ACCEPTED)" 1
}

@test "reinstall: nothing starts until setup; setup with no changes starts feeding" {
    install_all
    sleep 1
    if feed_runs; then fail "readsb started on reinstall"; fi
    answers no ok keep keep ok
    run flightsurf-feeder setup
    echo "$output"
    assert_success
    assert_output --partial "No changes"
    systemctl is-active --quiet "$FEED"
    feed_runs
}

@test "purge: deletes settings and state, keeps a copy of the UUID" {
    uuid=$(cat "$UUID_FILE")
    run apt-get purge -y flightsurf-feeder
    echo "$output"
    assert_success
    assert_output --partial "your feeder UUID was saved to /var/backups/flightsurf-uuid."
    [[ ! -e /etc/flightsurf && ! -e $STATE ]]
    run bash -c "cat /var/backups/flightsurf-uuid.*"
    assert_output "$uuid"
    if feed_runs; then fail "readsb still runs"; fi
    apt-get purge -y flightsurf-readsb flightsurf-mlat-client >/dev/null
}

@test "migration: a script install keeps its UUID, settings and service state" {
    systemctl reset-failed &>/dev/null || true
    bash /src/tests/integration/prepare.sh
    cat >/etc/default/flightsurf <<EOF
INPUT="127.0.0.1:30005"
INPUT_TYPE="dump1090"
USER="legacy-name"
LATITUDE="48.12345"
LONGITUDE="11.54321"
ALTITUDE="500m"
REDUCE_INTERVAL="0.5"
PRIVACY="--privacy"
TERMS_ACCEPTED="1"
MLATSERVER="feed.flightsurf.io:36090"
UUID_FILE="--uuid-file /usr/local/share/flightsurf/flightsurf-uuid"
TARGET="$LOCAL_TARGET"
NET_OPTIONS="--net-heartbeat 60"
CUSTOM_LOCAL_SETTING="keep me"
EOF
    systemctl enable --now "$FEED" &>/dev/null
    systemctl mask --now "$MLAT" &>/dev/null
    legacy_uuid=$(cat /usr/local/share/flightsurf/flightsurf-uuid)
    legacy_sum=$(sha256sum /etc/default/flightsurf)
    # Existing installations have none of the new package ownership guards.
    for name in install.sh setup.sh update.sh uninstall.sh; do
        cp "/src/tests/fixtures/legacy/$name.txt" "/usr/local/share/flightsurf/git/$name"
    done
    cp /src/tests/fixtures/legacy/uninstall.sh.txt /usr/local/share/flightsurf/uninstall.sh

    install_all
    assert_output --partial "UUID: copied"
    assert_equal "$(cat "$UUID_FILE")" "$legacy_uuid"
    assert_equal "$(value LATITUDE)" 48.12345
    assert_equal "$(value CUSTOM_LOCAL_SETTING)" "keep me"
    assert_equal "$(value PRIVACY)" "--privacy"
    assert_equal "$(value UUID_FILE)" "--uuid-file $UUID_FILE"
    assert_equal "$(value MLAT_ENABLED)" true
    assert_equal "$(sha256sum /etc/default/flightsurf)" "$legacy_sum"
    # Service state kept; the running feed now runs the packaged readsb.
    assert_equal "$(systemctl is-enabled "$FEED")" enabled
    assert_equal "$(systemctl is-enabled "$MLAT")" masked
    sleep 2
    systemctl is-active --quiet "$FEED"
    feed_runs
    grep -q "/usr/lib/flightsurf-feeder/" /lib/systemd/system/$FEED.service
    [[ -e /usr/local/share/flightsurf/MIGRATED-TO-PACKAGE.txt ]]
    for name in install.sh setup.sh update.sh uninstall.sh; do
        cmp "/src/tests/fixtures/legacy/$name.txt" "/usr/local/share/flightsurf/git/$name.pre-package"
    done
}

@test "migration: the legacy scripts refuse to touch the package files" {
    unit_sum=$(sha256sum /lib/systemd/system/$FEED.service)
    run bash /usr/local/share/flightsurf/git/update.sh
    assert_failure
    assert_output --partial "managed by the flightsurf-feeder package"
    run bash /usr/local/share/flightsurf/uninstall.sh
    assert_failure
    run bash /usr/local/share/flightsurf/git/setup.sh
    assert_failure
    assert_output --partial "managed by the flightsurf-feeder package"
    run bash /usr/local/share/flightsurf/git/install.sh
    assert_failure
    assert_output --partial "managed by the flightsurf-feeder package"
    assert_equal "$(sha256sum /lib/systemd/system/$FEED.service)" "$unit_sum"
    systemctl is-active --quiet "$FEED"
}

@test "migration: setup afterwards does not ask for the terms again" {
    answers yes keep ok keep keep keep ok
    run flightsurf-feeder setup
    echo "$output"
    cat "$WHIPTAIL_LOG"
    assert_success
    if grep -q "feeder terms" "$WHIPTAIL_LOG"; then fail "asked for the terms again"; fi
}
