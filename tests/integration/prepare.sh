#!/bin/bash
# Prepares the systemd test container like an installed feeder, without
# building anything: the repository in $IPATH/git, the wrapper scripts and
# service files installed as update.sh does, and stub binaries.
set -euo pipefail

IPATH=/usr/local/share/flightsurf
SRC=${1:-/src}

mkdir -p "$IPATH/venv/bin"
rm -rf "$IPATH/git"
mkdir -p "$IPATH/git"
tar -C "$SRC" --exclude=.git -cf - . | tar -C "$IPATH/git" -xf -
cp "$IPATH/git"/scripts/*.sh "$IPATH/git/uninstall.sh" "$IPATH/"
cp "$IPATH/git"/scripts/flightsurf-feed.service "$IPATH/git"/scripts/flightsurf-mlat.service /lib/systemd/system/

printf '#!/bin/sh\nexec sleep infinity\n' >"$IPATH/feed-flightsurf"
# The MLAT client stub records its arguments for the tests.
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/bin/sh\necho "$*" >"/tmp/mlat-client-args.${FS_MLAT_INSTANCE:-1}"\nexec sleep infinity\n' >"$IPATH/venv/bin/mlat-client"
chmod 0755 "$IPATH/feed-flightsurf" "$IPATH/venv/bin/mlat-client"
echo 11111111-2222-3333-4444-555555555555 >"$IPATH/flightsurf-uuid"
rm -f "$IPATH/mlat-state"

id -u flightsurf &>/dev/null || useradd --system --home-dir "$IPATH" --no-create-home flightsurf
install -m 0755 "$IPATH/git/tests/helpers/whiptail" /usr/local/bin/whiptail
systemctl daemon-reload
# A decoder stand-in: something listening on the default Beast port.
systemctl is-active --quiet fake-decoder || systemd-run --quiet --unit fake-decoder nc -lk 127.0.0.1 30005
