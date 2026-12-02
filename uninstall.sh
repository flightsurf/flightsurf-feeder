#!/bin/bash
# The flightsurf-feeder package owns the feeder now: these scripts must not
# overwrite its files (see packaging/feeder/migrate.sh).
if dpkg-query -W -f='${Status}' flightsurf-feeder 2>/dev/null | grep -q 'ok installed' \
    || rpm -q flightsurf-feeder &>/dev/null; then
    echo "This feeder is managed by the flightsurf-feeder package. Use:"
    echo "  sudo apt update && sudo apt upgrade     (update; Fedora: sudo dnf upgrade)"
    echo "  sudo flightsurf-feeder setup            (settings)"
    echo "  sudo apt remove flightsurf-feeder       (remove; Fedora: sudo dnf remove)"
    exit 1
fi

set -x

IPATH=${FS_IPATH:-/usr/local/share/flightsurf}

# The UUID path the clients use (UUID_FILE in the config), read before the
# shared helpers are removed.
UUID_PATH="$IPATH/flightsurf-uuid"
# shellcheck source=scripts/flightsurf-lib.sh
if source "$IPATH/flightsurf-lib.sh" 2>/dev/null; then
    UUID_PATH=$(fs_uuid_path)
fi
UUID_REAL=$(readlink -m -- "$UUID_PATH")
IPATH=$(readlink -m -- "$IPATH")

systemctl disable --now flightsurf-mlat
systemctl disable --now flightsurf-mlat2 &>/dev/null
systemctl disable --now flightsurf-feed

if [[ -d /usr/local/share/tar1090/html-flightsurf ]]; then
    bash /usr/local/share/tar1090/uninstall.sh flightsurf
fi

rm -f /lib/systemd/system/flightsurf-mlat.service
rm -f /lib/systemd/system/flightsurf-mlat2.service
rm -f /lib/systemd/system/flightsurf-feed.service

# Remove the installed files but keep the UUID (and its backups) in place: it
# identifies this feeder, its stats and its claim. Nothing is copied or moved.
if [[ -d $IPATH && $IPATH == /* && $IPATH != / ]]; then
    while IFS= read -r -d '' entry; do
        case ${entry##*/} in flightsurf-uuid | flightsurf-uuid.*) continue ;; esac
        # Preserve both a configured symlink and its resolved UUID target,
        # including the top-level directory of a nested UUID and its backups.
        if [[ $UUID_PATH == "$entry" || $UUID_PATH == "$entry/"* \
            || $UUID_REAL == "$entry" || $UUID_REAL == "$entry/"* \
            || $entry == "$UUID_PATH."* || $entry == "$UUID_REAL."* ]]; then
            continue
        fi
        rm -rf -- "$entry"
    done < <(find "$IPATH" -mindepth 1 -maxdepth 1 -print0)
fi

set +x

echo -----
echo "FlightSurf feed scripts have been uninstalled!"
if [[ -f $UUID_PATH ]]; then
    echo "Your feeder UUID was kept in $UUID_PATH"
fi
