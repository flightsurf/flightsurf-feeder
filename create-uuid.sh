#!/bin/bash
# Creates this feeder's UUID if there is none. The UUID identifies the feeder
# (its stats and its claim), so an existing one is never replaced or
# overwritten silently.
#
# --regenerate: replace an INVALID UUID file with a new UUID. The invalid file
# is backed up first. A valid UUID is never replaced.
# --quiet: print only problems (used by setup, whose final result shows the
# UUID and how to claim it).

IPATH=${FS_IPATH:-/usr/local/share/flightsurf}
BOOT_UUID=${FS_BOOT_UUID:-/boot/flightsurf-uuid}
UUID_RE='^\{?[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}\}?$'

REGENERATE=no QUIET=no
for arg in "$@"; do
    case $arg in
        --regenerate) REGENERATE=yes ;;
        --quiet) QUIET=yes ;;
    esac
done
# say TEXT: informational output, left out with --quiet.
say() { [[ $QUIET == yes ]] || echo "$@"; }

# UUID_FILE from the config (through the shared helpers), else the default.
UUID_FILE="$IPATH/flightsurf-uuid"
LIB="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/scripts/flightsurf-lib.sh"
# shellcheck source=scripts/flightsurf-lib.sh
if [[ -f $LIB ]] && source "$LIB"; then
    UUID_FILE=$(fs_uuid_path)
fi

mkdir -p "$(dirname "$UUID_FILE")"
# Older installs kept the UUID in /boot.
if [[ -f $BOOT_UUID ]]; then
    if [[ ! -e $UUID_FILE ]]; then
        echo "Moving your existing UUID from $BOOT_UUID to $UUID_FILE (the UUID stays the same)."
        if ! mv -n "$BOOT_UUID" "$UUID_FILE" || [[ ! -f $UUID_FILE ]]; then
            echo "ERROR: could not move $BOOT_UUID to $UUID_FILE. Nothing was replaced."
            exit 1
        fi
    elif ! cmp -s "$BOOT_UUID" "$UUID_FILE"; then
        echo "------------"
        echo "WARNING: there are two different UUID files:"
        echo "  $UUID_FILE: $(head -c 100 "$UUID_FILE")  (in use)"
        echo "  $BOOT_UUID: $(head -c 100 "$BOOT_UUID")  (from an older install)"
        echo "Neither was changed. This feeder keeps using $UUID_FILE."
        echo "If the claimed UUID is the one in $BOOT_UUID, copy it over yourself:"
        echo "  sudo cp $UUID_FILE $UUID_FILE.old && sudo cp $BOOT_UUID $UUID_FILE"
        echo "------------"
    fi
fi

function generateUUID() {
    local uuid tmp
    uuid=$(cat /proc/sys/kernel/random/uuid) || return 1
    tmp=$(mktemp "$UUID_FILE.tmp.XXXXXX") || return 1
    if ! echo "$uuid" >"$tmp" || ! chmod 0644 "$tmp" || ! mv -n "$tmp" "$UUID_FILE" || [[ -e $tmp ]]; then
        rm -f "$tmp"
        echo "ERROR: could not write $UUID_FILE."
        return 1
    fi
    say "New UUID: $uuid"
}

if [[ -e $UUID_FILE ]]; then
    UUID=$(cat "$UUID_FILE")
    if [[ $UUID =~ $UUID_RE ]]; then
        say "Using existing valid UUID ($UUID) from $UUID_FILE"
    elif [[ $REGENERATE == yes ]]; then
        BACKUP="$UUID_FILE.invalid-$(date +%Y%m%d-%H%M%S)"
        echo "$UUID_FILE does not hold a valid UUID. As requested, creating a new one."
        echo "This feeder then shows up as a new feeder; claim it again with the new UUID."
        if ! mv -n "$UUID_FILE" "$BACKUP" || [[ -e $UUID_FILE ]]; then
            echo "ERROR: could not back up $UUID_FILE. Nothing was replaced."
            exit 1
        fi
        echo "The invalid file was kept as $BACKUP"
        generateUUID || exit 1
    else
        echo "------------"
        echo "ERROR: $UUID_FILE does not hold a valid UUID:"
        echo "  $(head -c 100 "$UUID_FILE")"
        echo "It was NOT replaced: the UUID identifies this feeder, its stats and its claim."
        echo "Fix the file if you know the right UUID (show-uuid.sh, or your feeder page on flightsurf.io)."
        echo "Or create a new UUID (this feeder then shows up as a new feeder):"
        echo "  sudo ${FS_REGENERATE_UUID_COMMAND:-bash $IPATH/git/create-uuid.sh --regenerate}"
        echo "------------"
        exit 1
    fi
else
    # not found generate uuid and save it
    say "No UUID file found, generating a new UUID..."
    generateUUID || exit 1
fi

say "Claim this feeder at https://flightsurf.io/feeders to see its stats; show the UUID again with:"
say "  ${FS_SHOW_UUID_COMMAND:-bash $IPATH/git/scripts/show-uuid.sh}"

exit 0
