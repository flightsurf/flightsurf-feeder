#!/bin/bash
# Takes over a feeder installed with the FlightSurf scripts (install.sh /
# update.sh under /usr/local/share/flightsurf) into the Debian package:
#   - UUID: copied to /var/lib/flightsurf (the legacy file stays in place);
#     a UUID already there is never replaced.
#   - settings: /etc/default/flightsurf becomes /etc/flightsurf/feeder.conf,
#     unless that was already changed; the legacy file stays as it is.
#   - service state: the units keep their names, so enabled, disabled and
#     masked states stay; running services are restarted by the postinst.
#   - the legacy updater: update.sh, setup.sh and uninstall.sh refuse to run
#     while the package is installed (they check for it), and a note is left
#     in /usr/local/share/flightsurf.
# Nothing is deleted. --if-needed: only when not migrated yet (quiet).
set -uo pipefail

LIBDIR=${FS_PACKAGE_LIBDIR:-/usr/lib/flightsurf-feeder}
# shellcheck source=scripts/flightsurf-lib.sh
source "$LIBDIR/scripts/flightsurf-lib.sh"

LEGACY_IPATH=${FS_LEGACY_IPATH:-/usr/local/share/flightsurf}
LEGACY_CONFIG=${FS_LEGACY_CONFIG:-/etc/default/flightsurf}
DEFAULT_CONFIG=${FS_DEFAULT_CONFIG:-/usr/share/flightsurf-feeder/feeder.conf.default}
MARKER=$FS_STATE_DIR/migrated-from-script
UUID_RE='^\{?[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}\}?$'

if [[ ! -f $LEGACY_CONFIG ]]; then
    [[ ${1-} == --if-needed ]] || echo "No script install found ($LEGACY_CONFIG): nothing to migrate."
    exit 0
fi
if [[ -e $MARKER ]]; then
    [[ ${1-} == --if-needed ]] || echo "Already migrated on $(cat "$MARKER")."
    exit 0
fi

echo "Migrating the FlightSurf script install to the flightsurf-feeder package ..."
mkdir -p "$FS_STATE_DIR" || exit 1
fail=0

if ! fs_config_load "$LEGACY_CONFIG"; then
    echo "ERROR: could not read $LEGACY_CONFIG. Nothing was migrated."
    exit 1
fi

## UUID

LEGACY_UUID="$LEGACY_IPATH/flightsurf-uuid"
if [[ ${CFG_UUID_FILE-} =~ ^[[:space:]]*--uuid-file[=[:space:]]+([^[:space:]]+)[[:space:]]*$ ]]; then
    LEGACY_UUID=${BASH_REMATCH[1]}
fi
NEW_UUID_FILE=${CFG_UUID_FILE-}
if [[ $LEGACY_UUID == "$LEGACY_IPATH"/* ]]; then
    # Under the script install: copy it to the package state directory.
    NEW_UUID_FILE="--uuid-file $FS_UUID_DEFAULT"
    if [[ -f $LEGACY_UUID ]]; then
        if [[ ! -e $FS_UUID_DEFAULT ]]; then
            if cp -p -- "$LEGACY_UUID" "$FS_UUID_DEFAULT" && cmp -s -- "$LEGACY_UUID" "$FS_UUID_DEFAULT"; then
                chmod 0644 "$FS_UUID_DEFAULT" || fail=1
                echo "UUID: copied $LEGACY_UUID to $FS_UUID_DEFAULT ($(head -c 40 "$FS_UUID_DEFAULT"))."
            else
                echo "ERROR: could not copy $LEGACY_UUID to $FS_UUID_DEFAULT."
                rm -f -- "$FS_UUID_DEFAULT"
                NEW_UUID_FILE=${CFG_UUID_FILE-}
                fail=1
            fi
        elif ! cmp -s -- "$LEGACY_UUID" "$FS_UUID_DEFAULT"; then
            echo "WARNING: two different UUIDs. Neither was changed; the package uses $FS_UUID_DEFAULT."
            echo "  $FS_UUID_DEFAULT: $(head -c 40 "$FS_UUID_DEFAULT")"
            echo "  $LEGACY_UUID: $(head -c 40 "$LEGACY_UUID")  (script install)"
            echo "If the claimed UUID is the second one: sudo cp $LEGACY_UUID $FS_UUID_DEFAULT"
        fi
        if ! [[ $(cat "$LEGACY_UUID") =~ $UUID_RE ]]; then
            echo "WARNING: $LEGACY_UUID does not hold a valid UUID; it was copied as it is."
        fi
    else
        echo "UUID: none in the script install; setup creates one."
    fi
else
    echo "UUID: kept at $LEGACY_UUID (UUID_FILE in the settings)."
fi

# Do not save a fallback UUID path after a copy failure: a retry must still
# import the legacy settings with the package UUID path.
if ((fail)); then
    echo "Migration stopped: UUID copy failed. Fix the error and run flightsurf-feeder migrate again."
    exit 1
fi

## SETTINGS

CONFIG=$FLIGHTSURF_CONFIG
if [[ -e $CONFIG ]] && ! cmp -s -- "$CONFIG" "$DEFAULT_CONFIG"; then
    echo "Settings: $CONFIG was already changed, so it was kept; $LEGACY_CONFIG was not copied."
else
    tmp=$(mktemp)
    # The legacy file as it is (comments and custom settings included), with
    # the UUID path of the package.
    # fs_config_migrate brings older settings up to date (feed target, MLAT
    # flag) on the copy, so the package config gets one save and one backup.
    if fs_config_merge "$LEGACY_CONFIG" "$tmp" UUID_FILE "$NEW_UUID_FILE" \
        && fs_config_migrate "$tmp" >/dev/null && rm -f -- "$tmp".bak-* \
        && fs_config_save "$CONFIG" "$tmp"; then
        echo "Settings: $LEGACY_CONFIG copied to $CONFIG (package default kept as $FS_LAST_BACKUP)."
    else
        echo "ERROR: could not write $CONFIG; it is unchanged."
        fail=1
    fi
    rm -f -- "$tmp"
fi

## STATE

if [[ -f $LEGACY_IPATH/mlat-state && ! -e $FS_STATE_DIR/mlat-state ]]; then
    cp -p -- "$LEGACY_IPATH/mlat-state" "$FS_STATE_DIR/mlat-state" || fail=1
fi

# Leave entry scripts untouched if the data migration failed.
if ((fail)); then
    echo "Migration stopped: settings or state could not be copied. Fix the error and retry."
    exit 1
fi

## LEGACY UPDATER

# Older installed scripts do not have package guards. Keep their exact bytes
# next to each entry point, then atomically install a guard. Without the package
# the guard runs the saved script, preserving the legacy recovery path.
guard_legacy_script() {
    local script=$1 backup="$1.pre-package" tmp
    [[ -f $script ]] || return 0
    if grep -qx '# FlightSurf package migration guard' "$script"; then
        [[ -f $backup ]]
        return
    fi
    if [[ -e $backup ]]; then
        echo "ERROR: refusing to overwrite existing legacy backup $backup."
        return 1
    fi
    if ! cp -p -- "$script" "$backup"; then
        rm -f -- "$backup"
        return 1
    fi
    tmp=$(mktemp) || { rm -f -- "$backup"; return 1; }
    if ! cat >"$tmp" <<'GUARD'
#!/bin/bash
# FlightSurf package migration guard
if dpkg-query -W -f='${Status}' flightsurf-feeder 2>/dev/null | grep -q 'ok installed' \
    || rpm -q flightsurf-feeder &>/dev/null; then
    echo "This feeder is managed by the flightsurf-feeder package. Use: sudo flightsurf-feeder setup"
    exit 1
fi
exec bash "${BASH_SOURCE[0]}.pre-package" "$@"
GUARD
    then
        rm -f -- "$tmp" "$backup"
        return 1
    fi
    if ! fs_config_save "$script" "$tmp"; then
        rm -f -- "$tmp" "$backup"
        return 1
    fi
    rm -f -- "$tmp"
}

for dir in "$LEGACY_IPATH" "$LEGACY_IPATH/git"; do
    for name in install.sh setup.sh update.sh uninstall.sh; do
        if ! guard_legacy_script "$dir/$name"; then
            echo "ERROR: could not guard $dir/$name. Fix the error and retry migration."
            exit 1
        fi
    done
done

if [[ -d $LEGACY_IPATH ]]; then
    if ! cat >"$LEGACY_IPATH/MIGRATED-TO-PACKAGE.txt" <<EOF
This feeder now runs from the flightsurf-feeder Debian package (migrated on
$(date -u '+%Y-%m-%d %H:%M UTC')). The files here are no longer used, and the
scripts here (update.sh, setup.sh, uninstall.sh) refuse to run while the
package is installed.

Update: sudo apt update && sudo apt upgrade   (Fedora: sudo dnf upgrade)
Settings: sudo flightsurf-feeder setup   (stored in $CONFIG)

Your UUID was copied to $FS_UUID_DEFAULT. Once the feeder runs well, you may
delete this directory: sudo rm -rf $LEGACY_IPATH
EOF
    then
        echo "ERROR: could not write the migration notice; retry migration."
        exit 1
    fi
fi
if [[ -e /lib/systemd/system/flightsurf-mlat2.service ]]; then
    echo "NOTE: the second MLAT client (flightsurf-mlat2) still runs from the script install."
    echo "  Remove it with: sudo systemctl disable --now flightsurf-mlat2 && sudo rm /lib/systemd/system/flightsurf-mlat2.service"
fi

# Completion is recorded only after data and entry-point protection succeed.
# setup-done is needed too; remove it if the final marker cannot be saved.
if ! touch "$FS_STATE_DIR/setup-done"; then
    echo "ERROR: could not record setup completion; retry migration."
    exit 1
fi
if ! date -u '+%Y-%m-%d %H:%M UTC' >"$MARKER"; then
    rm -f -- "$MARKER" "$FS_STATE_DIR/setup-done"
    echo "ERROR: could not record migration completion; retry migration."
    exit 1
fi
echo "Migration done. Legacy settings, UUID and original entry scripts were preserved."
