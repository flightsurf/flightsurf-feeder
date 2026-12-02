#!/bin/bash
# shellcheck disable=SC2034 # FS_* values are read by the scripts that source this
# Shared FlightSurf feeder helpers: input validation, the MLAT rule, merging and
# saving /etc/default/flightsurf, and (re)starting the services.
#
# Sourced by configure.sh, setup.sh, update.sh and flightsurf-mlat.sh. It only
# defines functions and FS_* defaults, so it is safe to source after a config.

# The Debian package ships flightsurf-paths.sh next to this file; it sets the
# package paths (/etc/flightsurf, /var/lib/flightsurf, /usr/lib/...). Without
# it the script install paths below apply.
# shellcheck source=/dev/null
[[ ! -r ${BASH_SOURCE[0]%/*}/flightsurf-paths.sh ]] || source "${BASH_SOURCE[0]%/*}/flightsurf-paths.sh"
FS_IPATH=${FS_IPATH:-/usr/local/share/flightsurf}
FLIGHTSURF_CONFIG=${FLIGHTSURF_CONFIG:-/etc/default/flightsurf}
# The feed client (readsb) and MLAT client programs.
FS_FEED_BIN=${FS_FEED_BIN:-$FS_IPATH/feed-flightsurf}
FS_MLAT_BIN=${FS_MLAT_BIN:-$FS_IPATH/venv/bin/mlat-client}
# Where a new UUID goes when the config sets no UUID_FILE.
FS_UUID_DEFAULT=${FS_UUID_DEFAULT:-$FS_IPATH/flightsurf-uuid}
# Commands shown to the user.
FS_SETUP_COMMAND=${FS_SETUP_COMMAND:-bash $FS_IPATH/git/setup.sh}
FS_SHOW_UUID_COMMAND=${FS_SHOW_UUID_COMMAND:-bash $FS_IPATH/git/scripts/show-uuid.sh}
FS_STATUS_COMMAND=${FS_STATUS_COMMAND:-bash $FS_IPATH/git/scripts/status.sh}
FS_FEED_SERVICE=flightsurf-feed
FS_MLAT_SERVICE=flightsurf-mlat
FS_MLAT2_SERVICE=flightsurf-mlat2
# Set by fs_config_save: the backup of the previous config, if any.
FS_LAST_BACKUP=""

## VALIDATION

# A plain decimal number: optional sign, digits, optional fraction. No
# exponents, spaces or trailing text (awk alone would accept "12abc").
fs_is_number() {
    [[ $1 =~ ^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]]
}

# fs_in_range VALUE MIN MAX: inclusive bounds. VALUE must pass fs_is_number.
fs_in_range() {
    LC_ALL=C awk -v v="$1" -v lo="$2" -v hi="$3" \
        'BEGIN { v += 0; lo += 0; hi += 0; exit !(v >= lo && v <= hi) }'
}

fs_valid_lat() { fs_is_number "$1" && fs_in_range "$1" -90 90; }
fs_valid_lon() { fs_is_number "$1" && fs_in_range "$1" -180 180; }

# Altitude as typed, tidied: lower case, without spaces ("255 FT" -> "255ft").
fs_tidy_alt() {
    local v=${1,,}
    printf '%s' "${v//[[:space:]]/}"
}

# Altitude typed in setup: digits (optionally a fraction) plus m or ft; case
# and spaces do not matter.
fs_valid_alt_input() {
    [[ $(fs_tidy_alt "$1") =~ ^-?[0-9]+([.][0-9]+)?(m|ft)$ ]]
}

# Altitude as stored: negative values are kept as plain metres (mlat-client
# would read "-12m" as an option), so the unit is optional here.
fs_valid_alt_stored() {
    [[ $1 =~ ^-?[0-9]+([.][0-9]+)?(m|ft)?$ ]]
}

# Converts a valid typed altitude into its stored form.
fs_normalize_alt() {
    local v
    v=$(fs_tidy_alt "$1")
    if [[ $v =~ ^-([0-9]+([.][0-9]+)?)ft$ ]]; then
        LC_ALL=C awk -v n="${BASH_REMATCH[1]}" 'BEGIN { printf "-%0.2f", n / 3.28 }'
    elif [[ $v =~ ^-([0-9]+([.][0-9]+)?)m$ ]]; then
        printf -- '-%s' "${BASH_REMATCH[1]}"
    else
        printf '%s' "$v"
    fi
}

# Shows a stored altitude the way setup asks for it (with a unit).
fs_alt_for_display() {
    if [[ $1 =~ ^-?[0-9]+([.][0-9]+)?$ ]]; then
        printf '%sm' "$1"
    else
        printf '%s' "$1"
    fi
}

# MLAT name: letters, digits, '_', '-' and spaces; anything else becomes '_'.
# Leading and trailing spaces are dropped.
fs_sanitize_name() {
    local v
    v=$(printf '%s' "$1" | tr -c 'a-zA-Z0-9_ -' '_')
    v=${v#"${v%%[! ]*}"}
    printf '%s' "${v%"${v##*[! ]}"}"
}

# Longest MLAT name setup accepts.
FS_NAME_MAX=32

## MLAT RULE

# fs_mlat_state FLAG_PRESENT FLAG USER LATITUDE LONGITUDE
# Prints enabled, disabled, inconsistent or invalid. Returns 0 only for enabled.
# - MLAT_ENABLED present (FLAG_PRESENT=1): "true" or "false" decides; any other
#   value is a configuration error and MLAT stays off.
# - Absent (legacy configs): off if USER is 0 or disable. A real name together
#   with a LATITUDE or LONGITUDE of exactly "0", an empty name or an invalid
#   coordinate is inconsistent: MLAT stays off until setup asks the user.
fs_mlat_state() {
    local present=$1 flag=$2 user=$3 lat=$4 lon=$5 state
    if [[ $present == 1 ]]; then
        case $flag in
            true) state=enabled ;;
            false) state=disabled ;;
            *) state=invalid ;;
        esac
    elif [[ $user == 0 || $user == disable ]]; then
        state=disabled
    elif [[ $lat == 0 || $lon == 0 || -z $user ]] || ! fs_valid_lat "$lat" || ! fs_valid_lon "$lon"; then
        state=inconsistent
    else
        state=enabled
    fi
    printf '%s\n' "$state"
    [[ $state == enabled ]]
}

## TERMS

# The terms version this release requires. Raise it with every change to
# TERMS.md: setup and update.sh then ask feeders to accept the new version.
FS_TERMS_VERSION=1
FS_TERMS_URL="https://github.com/flightsurf/flightsurf-feeder/blob/main/TERMS.md"
# Local state written by root (the MLAT state of the last setup).
FS_STATE_DIR=${FS_STATE_DIR:-$FS_IPATH}

# fs_terms_check ACCEPTED: may this feeder transmit? ACCEPTED is TERMS_ACCEPTED
# from the config. Sets FS_TERMS_STATE and returns 0 when transmitting is
# allowed:
#   accepted  the required version (or a newer one) is accepted
#   outdated  an older version is accepted: still transmits; setup and
#             update.sh ask for the new version
#   missing   no terms were accepted (TERMS_ACCEPTED missing, 0 or invalid):
#             a new install, nothing is sent until setup gets acceptance
fs_terms_check() {
    local accepted=$1
    if ! [[ $accepted =~ ^[0-9]+$ ]] || ((10#$accepted == 0)); then
        FS_TERMS_STATE=missing
        return 1
    fi
    if ((10#$accepted >= FS_TERMS_VERSION)); then
        FS_TERMS_STATE=accepted
    else
        FS_TERMS_STATE=outdated
    fi
    return 0
}

# fs_terms_message: one line explaining the last fs_terms_check result.
fs_terms_message() {
    local accept="accept them with: sudo $FS_SETUP_COMMAND"
    case $FS_TERMS_STATE in
        accepted) echo "FlightSurf feeder terms version $FS_TERMS_VERSION accepted." ;;
        outdated) echo "The FlightSurf feeder terms changed (version $FS_TERMS_VERSION); still transmitting under the version you accepted; $accept" ;;
        *) echo "NOT TRANSMITTING: the FlightSurf feeder terms (version $FS_TERMS_VERSION) were never accepted; $accept" ;;
    esac
}

## CONFIGURATION

FS_CONFIG_KEYS=(INPUT INPUT_TYPE USER LATITUDE LONGITUDE ALTITUDE MLAT_ENABLED TERMS_ACCEPTED UAT_INPUT UUID_FILE TARGET)

# fs_config_load FILE: sets CFG_<KEY> and CFG_HAS_<KEY> (0 or 1) for every key
# in FS_CONFIG_KEYS. The file is sourced in a clean shell, so the caller's
# environment (USER in particular) does not leak into the values.
fs_config_load() {
    local file=$1 key out
    for key in "${FS_CONFIG_KEYS[@]}"; do
        unset "CFG_$key"
        printf -v "CFG_HAS_$key" 0
    done
    [[ -e $file ]] || return 0
    # shellcheck disable=SC2016 # expanded by the inner shell
    out=$(env -i PATH="$PATH" bash --noprofile --norc -c '
        file=$1; shift
        unset USER
        source "$file" >/dev/null 2>&1 </dev/null
        for key in "$@"; do
            if [[ -n ${!key+x} ]]; then
                printf "CFG_HAS_%s=1\nCFG_%s=%q\n" "$key" "$key" "${!key}"
            fi
        done' _ "$file" "${FS_CONFIG_KEYS[@]}") || return 1
    eval "$out"
}

# Quotes a value for KEY="value" so that sourcing gives back the same string.
fs_quote_value() {
    local v=$1
    v=${v//\\/\\\\}
    v=${v//\"/\\\"}
    v=${v//\$/\\\$}
    v=${v//\`/\\\`}
    printf '"%s"' "$v"
}

# fs_config_merge SRC DEST KEY VALUE [KEY VALUE ...]
# Copies SRC (may be missing) to DEST, replacing the assignment lines of the
# given keys and appending keys that are not there yet. Every other line
# (comments, other settings, unknown keys) is kept byte for byte.
fs_config_merge() {
    local src=$1 dest=$2 line key
    shift 2
    local -A want=() seen=()
    local -a order=()
    while (($# >= 2)); do
        if ! [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
            echo "fs_config_merge: invalid key '$1'" >&2
            return 1
        fi
        want[$1]=$2
        order+=("$1")
        shift 2
    done
    {
        if [[ -e $src ]]; then
            while IFS= read -r line || [[ -n $line ]]; do
                if [[ $line =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)= ]] \
                    && [[ -n ${want[${BASH_REMATCH[2]}]+x} ]]; then
                    key=${BASH_REMATCH[2]}
                    printf '%s%s=%s\n' "${BASH_REMATCH[1]}" "$key" "$(fs_quote_value "${want[$key]}")"
                    seen[$key]=1
                else
                    printf '%s\n' "$line"
                fi
            done <"$src"
        fi
        for key in "${order[@]}"; do
            [[ -n ${seen[$key]+x} ]] || printf '%s=%s\n' "$key" "$(fs_quote_value "${want[$key]}")"
        done
    } >"$dest"
}

# fs_config_save TARGET NEWFILE
# Backs up TARGET, then replaces it atomically (temp file + rename in the same
# directory) with NEWFILE's content. Symlinks are followed, so a symlinked
# config stays a symlink. On any failure TARGET is left as it was and the
# function returns 1. Sets FS_LAST_BACKUP (empty when there was no old file).
fs_config_save() {
    local target=$1 new=$2 real dir tmp backup=""
    FS_LAST_BACKUP=""
    real=$(readlink -f -- "$target") || return 1
    dir=$(dirname -- "$real")
    tmp=$(mktemp "$dir/.flightsurf.tmp.XXXXXX") || return 1
    if ! cat -- "$new" >"$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    if [[ -e $real ]]; then
        if ! chmod --reference="$real" -- "$tmp" || ! chown --reference="$real" -- "$tmp"; then
            rm -f -- "$tmp"
            return 1
        fi
        backup="$real.bak-$(date +%Y%m%d-%H%M%S)"
        while [[ -e $backup ]]; do backup+="x"; done
        if ! cp -p -- "$real" "$backup"; then
            rm -f -- "$tmp" "$backup"
            return 1
        fi
    elif ! chmod 0644 -- "$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    if ! sync -- "$tmp" 2>/dev/null; then sync; fi
    if ! mv -f -- "$tmp" "$real"; then
        rm -f -- "$tmp"
        return 1
    fi
    sync -- "$dir" 2>/dev/null || true
    FS_LAST_BACKUP=$backup
    return 0
}

# fs_config_update FILE KEY VALUE [KEY VALUE ...]: merge and save in one step.
fs_config_update() {
    local file=$1 tmp rc=0
    shift
    tmp=$(mktemp) || return 1
    fs_config_merge "$file" "$tmp" "$@" && fs_config_save "$file" "$tmp" || rc=1
    rm -f -- "$tmp"
    return $rc
}

# fs_config_migrate FILE (used by update.sh): adds missing settings, moves to
# the current feed target and writes MLAT_ENABLED for legacy configs whose MLAT
# state is clear. One atomic save with a backup; the rest of the file is kept.
fs_config_migrate() {
    local file=$1
    local -a changes=()
    local target state
    [[ -e $file ]] || return 0
    fs_config_load "$file" || return 1
    [[ $CFG_HAS_UAT_INPUT == 1 ]] || changes+=(UAT_INPUT "127.0.0.1:30978")
    [[ $CFG_HAS_UUID_FILE == 1 ]] || changes+=(UUID_FILE "--uuid-file $FS_UUID_DEFAULT")
    if [[ $CFG_HAS_TARGET == 1 ]]; then
        target=${CFG_TARGET//feed.flightsurf.io,30004,beast_reduce_out,feed.flightsurf.io,64004/feed.flightsurf.io,36004,beast_reduce_plus_out,feed.flightsurf.io,36005}
        target=${target//beast_reduce_out,feed.flightsurf.io,36005/beast_reduce_plus_out,feed.flightsurf.io,36005}
        [[ $target == "$CFG_TARGET" ]] || changes+=(TARGET "$target")
    fi
    if [[ $CFG_HAS_MLAT_ENABLED != 1 ]]; then
        state=$(fs_mlat_state 0 "" "${CFG_USER-}" "${CFG_LATITUDE-}" "${CFG_LONGITUDE-}") || true
        case $state in
            enabled) changes+=(MLAT_ENABLED true) ;;
            disabled) changes+=(MLAT_ENABLED false) ;;
            # inconsistent: leave MLAT off and the flag unset until setup asks.
        esac
    fi
    ((${#changes[@]})) || return 0
    if ! fs_config_update "$file" "${changes[@]}"; then
        echo "Could not update $file; it is unchanged."
        return 1
    fi
    echo "Updated $file (backup: $FS_LAST_BACKUP)"
}

## SERVICES

# Prints the unit file state: enabled, disabled, masked, not-found or another
# systemctl is-enabled value (static, ...).
fs_unit_state() {
    local state
    state=$(systemctl is-enabled "$1" 2>/dev/null) || true
    case $state in
        masked | masked-runtime) echo masked ;;
        enabled | enabled-runtime) echo enabled ;;
        "") echo not-found ;;
        *) echo "$state" ;;
    esac
}

# Installed = service unit and feed binary present (update.sh has run before).
fs_is_installed() {
    [[ -n $(systemctl list-unit-files "$FS_FEED_SERVICE.service" --no-legend 2>/dev/null) ]] \
        && [[ -x $FS_FEED_BIN ]]
}

# fs_apply OLD_MLAT NEW_MLAT (states from fs_mlat_state)
# Restarts the services so they read the saved config. Never rebuilds or runs
# update.sh. Masked and disabled services are left as they are; flightsurf-mlat
# is only enabled or disabled when MLAT was switched on or off in setup.
# Prints one line per service; returns 1 if a service that should run is not
# active after FLIGHTSURF_ACTIVATE_WAIT seconds.
fs_apply() {
    local old=$1 new=$2 feed mlat unit failed=0
    local -a check=()
    feed=$(fs_unit_state "$FS_FEED_SERVICE")
    mlat=$(fs_unit_state "$FS_MLAT_SERVICE")

    case $feed in
        masked) echo "$FS_FEED_SERVICE: masked, left as it is." ;;
        not-found) echo "$FS_FEED_SERVICE: not installed."; failed=1 ;;
        enabled)
            systemctl restart "$FS_FEED_SERVICE" || true
            check+=("$FS_FEED_SERVICE")
            ;;
        *)
            if systemctl is-active --quiet "$FS_FEED_SERVICE"; then
                systemctl restart "$FS_FEED_SERVICE" || true
                check+=("$FS_FEED_SERVICE")
            else
                echo "$FS_FEED_SERVICE: $feed and stopped, left as it is (start it with: sudo systemctl enable --now $FS_FEED_SERVICE)."
            fi
            ;;
    esac

    if [[ $mlat == masked ]]; then
        echo "$FS_MLAT_SERVICE: masked, left as it is."
    elif [[ $mlat == not-found ]]; then
        if [[ $new == enabled ]]; then
            echo "$FS_MLAT_SERVICE: not installed."
            failed=1
        fi
    elif [[ $new == enabled ]]; then
        if [[ $old != enabled ]]; then
            # MLAT was switched on in setup.
            systemctl enable "$FS_MLAT_SERVICE" &>/dev/null || true
            systemctl restart "$FS_MLAT_SERVICE" || true
            check+=("$FS_MLAT_SERVICE")
        elif [[ $mlat == enabled ]] || systemctl is-active --quiet "$FS_MLAT_SERVICE"; then
            systemctl restart "$FS_MLAT_SERVICE" || true
            check+=("$FS_MLAT_SERVICE")
        else
            echo "$FS_MLAT_SERVICE: $mlat and stopped, left as it is (start it with: sudo systemctl enable --now $FS_MLAT_SERVICE)."
        fi
    elif [[ $old == enabled ]]; then
        # MLAT was switched off in setup.
        systemctl disable --now "$FS_MLAT_SERVICE" &>/dev/null || true
        echo "$FS_MLAT_SERVICE: MLAT switched off, service stopped and disabled."
    else
        echo "$FS_MLAT_SERVICE: MLAT is off, service left as it is."
    fi

    # The optional second MLAT client (scripts/second-mlat.sh) reads the same
    # config and the same MLAT rule; restart it if it runs, never enable it.
    if [[ $(fs_unit_state "$FS_MLAT2_SERVICE") != masked ]] && systemctl is-active --quiet "$FS_MLAT2_SERVICE"; then
        systemctl restart "$FS_MLAT2_SERVICE" || true
        echo "$FS_MLAT2_SERVICE: restarted."
    fi

    fs_record_mlat_state "$new"

    if ((${#check[@]})); then
        sleep "${FLIGHTSURF_ACTIVATE_WAIT:-5}"
        for unit in "${check[@]}"; do
            if systemctl is-active --quiet "$unit"; then
                echo "$unit: restarted, running."
            else
                echo "$unit: FAILED to start (see: sudo journalctl -u $unit -n 20)."
                failed=1
            fi
        done
    fi
    return $failed
}

# The MLAT state the services were last set up for, so update.sh can tell
# whether MLAT_ENABLED was changed since (by hand, or by an older setup).
fs_record_mlat_state() {
    printf '%s\n' "$1" >"$FS_STATE_DIR/mlat-state" 2>/dev/null || true
}

# fs_recorded_mlat_state FALLBACK: prints the recorded state, or FALLBACK.
fs_recorded_mlat_state() {
    local state=""
    [[ -r $FS_STATE_DIR/mlat-state ]] && state=$(head -n 1 "$FS_STATE_DIR/mlat-state")
    case $state in
        enabled | disabled | inconsistent | invalid) printf '%s\n' "$state" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# fs_update_services FEED_FIRST MLAT_FIRST NEW_MLAT (used by update.sh after it
# installed the unit files). FEED_FIRST / MLAT_FIRST are "yes" when that unit
# did not exist before this update: only then is it enabled here. After that
# the fs_apply rule holds: disabled and masked services stay as they are, and
# flightsurf-mlat is only enabled or disabled when MLAT_ENABLED changed it.
# Without a recorded state (older installs) MLAT counts as unchanged.
fs_update_services() {
    local feed_first=$1 mlat_first=$2 new=$3 old
    systemctl daemon-reload || true
    if [[ $feed_first == yes ]]; then
        systemctl enable "$FS_FEED_SERVICE" &>/dev/null || true
    fi
    if [[ $mlat_first == yes && $new == enabled ]]; then
        systemctl enable "$FS_MLAT_SERVICE" &>/dev/null || true
    fi
    old=$(fs_recorded_mlat_state "$new")
    fs_apply "$old" "$new"
}

## UUID

# fs_uuid_path: the UUID file the feed and MLAT clients use, from UUID_FILE
# ("--uuid-file PATH") in the config; the default path if that is not set.
fs_uuid_path() {
    local path=""
    fs_config_load "$FLIGHTSURF_CONFIG" &>/dev/null || true
    if [[ ${CFG_UUID_FILE-} =~ ^[[:space:]]*--uuid-file[=[:space:]]+([^[:space:]]+)[[:space:]]*$ ]]; then
        path=${BASH_REMATCH[1]}
    fi
    printf '%s\n' "${path:-$FS_UUID_DEFAULT}"
}

## STATUS

# readsb (the feed client) writes stats.json and stats.prom here every 10 s.
FS_RUN_DIR=${FS_RUN_DIR:-/run/flightsurf-feed}

# fs_messages_total: messages the feed client has received from the decoder
# since it started: "messages" in aircraft.json (written every second), else
# the "total" block (the last one) of stats.json (every 10 s).
fs_messages_total() {
    local n=""
    if [[ -r $FS_RUN_DIR/aircraft.json ]]; then
        n=$(grep -o '"messages": *[0-9]*' "$FS_RUN_DIR/aircraft.json" | head -n 1 | grep -o '[0-9]*$')
    fi
    if [[ -z $n && -r $FS_RUN_DIR/stats.json ]]; then
        n=$(grep -o '"messages_valid": *[0-9]*' "$FS_RUN_DIR/stats.json" | tail -n 1 | grep -o '[0-9]*$')
    fi
    [[ -n $n ]] && printf '%s\n' "$n"
}

# fs_target_servers TARGET: prints "host port" for each server in the
# --net-connector options of TARGET (including failover servers).
fs_target_servers() {
    local -a words parts
    local i j
    read -r -a words <<<"$1"
    for ((i = 0; i < ${#words[@]}; i++)); do
        [[ ${words[i]} == --net-connector ]] || continue
        IFS=, read -r -a parts <<<"${words[i + 1]-}"
        for ((j = 0; j + 1 < ${#parts[@]}; j++)); do
            if [[ ${parts[j + 1]} =~ ^[0-9]{1,5}$ && ! ${parts[j]} =~ = ]]; then
                printf '%s %s\n' "${parts[j]}" "${parts[j + 1]}"
                j=$((j + 1))
            fi
        done
    done
}

# fs_server_connection TARGET: is the feed client connected to a FlightSurf
# server? Read from the feed client itself: readsb reports each outgoing
# connection in stats.prom (readsb_net_connector_status, seconds connected,
# 0 when not connected). Prints "connected HOST:PORT SECONDS",
# "disconnected" or "unknown" (no statistics yet); returns 0 when connected.
fs_server_connection() {
    local host port line secs
    [[ -r $FS_RUN_DIR/stats.prom ]] || { echo unknown; return 1; }
    while read -r host port; do
        line=$(grep -F "readsb_net_connector_status{host=\"$host\",port=\"$port\"}" "$FS_RUN_DIR/stats.prom" | head -n 1)
        secs=${line##* }
        if [[ $secs =~ ^[0-9]+$ ]] && ((secs > 0)); then
            echo "connected $host:$port $secs"
            return 0
        fi
    done < <(fs_target_servers "$1")
    echo disconnected
    return 1
}

# fs_decoder_reachable HOST:PORT: can this machine open the decoder's port?
# Only used to tell whether the data source exists before starting; it is not
# evidence that FlightSurf receives anything.
fs_decoder_reachable() {
    local host=${1%:*} port=${1##*:}
    [[ $port =~ ^[0-9]{1,5}$ && -n $host ]] || return 1
    # shellcheck disable=SC2016 # expanded by the inner shell
    timeout "${FLIGHTSURF_DECODER_TIMEOUT:-3}" bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$host" "$port" 2>/dev/null
}

# fs_receiver_data WINDOW: does the message count rise over WINDOW seconds?
# Waits for the first statistics first (readsb writes them 10 s after a
# restart; up to FLIGHTSURF_STATUS_FIRST_WAIT, 15 s). Prints
# "detected N", "none" or "unknown"; returns 0 when detected.
fs_receiver_data() {
    local window=$1 first second waited=0
    until first=$(fs_messages_total); do
        ((waited < ${FLIGHTSURF_STATUS_FIRST_WAIT:-15})) || { echo unknown; return 1; }
        sleep 1
        waited=$((waited + 1))
    done
    sleep "$window"
    second=$(fs_messages_total) || { echo unknown; return 1; }
    if ((second > first)); then
        echo "detected $((second - first))"
        return 0
    fi
    echo none
    return 1
}

## OUTPUT STYLE

# fs_style [FD|plain]: sets the FS_C_* colours, FS_G_* glyphs and FS_UI_W
# (line width) for output to FD (default 1). Colours only on a terminal, without
# NO_COLOR; "plain" never uses colour (for whiptail). Box lines and check marks
# need a UTF-8 locale; otherwise ASCII stands in.
fs_style() {
    local target=${1:-1} cols
    FS_C_OK="" FS_C_BAD="" FS_C_WARN="" FS_C_ACC="" FS_C_DIM="" FS_C_B="" FS_C_UL="" FS_C_0=""
    FS_UI_W=78
    if [[ $target != plain && -t $target ]]; then
        if [[ -z ${NO_COLOR-} && ${TERM:-dumb} != dumb ]]; then
            FS_C_OK=$'\e[32m' FS_C_BAD=$'\e[31m' FS_C_WARN=$'\e[33m' FS_C_ACC=$'\e[36m'
            FS_C_DIM=$'\e[2m' FS_C_B=$'\e[1m' FS_C_UL=$'\e[4m' FS_C_0=$'\e[0m'
        fi
        cols=$(tput cols 2>/dev/null) || cols=80
        [[ $cols =~ ^[0-9]+$ ]] || cols=80
        ((cols - 2 >= FS_UI_W)) || FS_UI_W=$((cols > 42 ? cols - 2 : 40))
    fi
    if [[ ${LC_ALL:-${LC_CTYPE:-${LANG-}}} =~ [Uu][Tt][Ff]-?8 ]]; then
        FS_G_OK="✔" FS_G_BAD="✘" FS_G_WARN="?" FS_G_OFF="–" FS_G_ARROW="→" FS_G_DOT="·"
        FS_G_H="─" FS_G_V="│" FS_G_TL="┌" FS_G_TR="┐" FS_G_BL="└" FS_G_BR="┘"
        FS_G_RTL="╭" FS_G_RTR="╮" FS_G_RBL="╰" FS_G_RBR="╯"
    else
        FS_G_OK="OK" FS_G_BAD="!!" FS_G_WARN="??" FS_G_OFF="--" FS_G_ARROW="->" FS_G_DOT="-"
        FS_G_H="-" FS_G_V="|" FS_G_TL="+" FS_G_TR="+" FS_G_BL="+" FS_G_BR="+"
        FS_G_RTL="+" FS_G_RTR="+" FS_G_RBL="+" FS_G_RBR="+"
    fi
}

# fs_ui_line N: N box line characters.
fs_ui_line() {
    local i out=""
    for ((i = 0; i < $1; i++)); do out+=$FS_G_H; done
    printf '%s' "$out"
}

# fs_ui_color KIND: the colour of ok, bad, warn or off.
fs_ui_color() {
    case $1 in
        ok) printf '%s' "$FS_C_OK" ;;
        bad) printf '%s' "$FS_C_BAD" ;;
        warn) printf '%s' "$FS_C_WARN" ;;
        *) printf '%s' "$FS_C_DIM" ;;
    esac
}

# fs_ui_banner KIND TITLE: the boxed "FLIGHTSURF · TITLE" heading.
fs_ui_banner() {
    local c inner=$((FS_UI_W - 2)) text
    c=$(fs_ui_color "$1")
    text="  FLIGHTSURF  $FS_G_DOT  $2"
    printf '%s%s%s%s%s\n' "$c" "$FS_G_RTL" "$(fs_ui_line "$inner")" "$FS_G_RTR" "$FS_C_0"
    printf '%s%s%s%s%*s%s%s%s\n' "$c" "$FS_G_V" "$FS_C_B" "$text" "$((inner - ${#text}))" "" "$FS_C_0$c" "$FS_G_V" "$FS_C_0"
    printf '%s%s%s%s%s\n' "$c" "$FS_G_RBL" "$(fs_ui_line "$inner")" "$FS_G_RBR" "$FS_C_0"
}

# fs_ui_row KIND LABEL VALUE: one checklist line; a bad value is coloured too.
# A value too long for the line wraps at word breaks, indented under itself.
fs_ui_row() {
    local c mark vc="" indent width word line="" l
    local -a words lines=()
    c=$(fs_ui_color "$1")
    case $1 in
        ok) mark=$FS_G_OK ;;
        bad) mark=$FS_G_BAD; vc=$c ;;
        warn) mark=$FS_G_WARN ;;
        *) mark=$FS_G_OFF ;;
    esac
    # The value column: 2 + mark + 2 + 23 (the label).
    indent=$((27 + ${#mark}))
    width=$((FS_UI_W - indent))
    ((width >= 20)) || width=20
    local -a tokens=()
    read -r -a words <<<"$3"
    # A number stays with its unit ("30 s", "for 43 s)").
    for word in "${words[@]}"; do
        if [[ $word =~ ^s\)?$ && ${#tokens[@]} -gt 0 && ${tokens[-1]} =~ ^[0-9]+$ ]]; then
            tokens[-1]+=" $word"
        else
            tokens+=("$word")
        fi
    done
    for word in "${tokens[@]}"; do
        if [[ -z $line ]]; then
            line=$word
        elif ((${#line} + 1 + ${#word} <= width)); then
            line+=" $word"
        else
            lines+=("$line")
            line=$word
        fi
    done
    lines+=("$line")
    printf '  %s%s%s  %-23s%s%s%s\n' "$c" "$mark" "$FS_C_0" "$2" "$vc" "${lines[0]}" "${vc:+$FS_C_0}"
    for l in "${lines[@]:1}"; do
        printf '%*s%s%s%s\n' "$indent" "" "$vc" "$l" "${vc:+$FS_C_0}"
    done
}

# fs_ui_uuid_box UUID|MESSAGE [bad]: the UUID in its own box, with the privacy
# note under it. "bad" shows a problem (no valid UUID) in its place.
fs_ui_uuid_box() {
    local inner=$((FS_UI_W - 6)) label="YOUR FEEDER UUID" vc=$FS_C_B c=$FS_C_ACC
    [[ ${2-} != bad ]] || vc=$FS_C_BAD
    printf '  %s%s%s %s%s%s%s %s%s%s\n' "$c" "$FS_G_TL" "$FS_G_H" "$FS_C_B" "$label" "$FS_C_0" "$c" \
        "$(fs_ui_line $((inner - ${#label} - 3)))" "$FS_G_TR" "$FS_C_0"
    printf '  %s%s%s%*s%s%s%s\n' "$c" "$FS_G_V" "$FS_C_0" "$inner" "" "$c" "$FS_G_V" "$FS_C_0"
    printf '  %s%s%s   %s%s%s%*s%s%s%s\n' "$c" "$FS_G_V" "$FS_C_0" "$vc" "$1" "$FS_C_0" \
        "$((inner - 3 - ${#1} > 0 ? inner - 3 - ${#1} : 0))" "" "$c" "$FS_G_V" "$FS_C_0"
    printf '  %s%s%s%*s%s%s%s\n' "$c" "$FS_G_V" "$FS_C_0" "$inner" "" "$c" "$FS_G_V" "$FS_C_0"
    printf '  %s%s%s%s%s\n' "$c" "$FS_G_BL" "$(fs_ui_line "$inner")" "$FS_G_BR" "$FS_C_0"
    printf '     %sKeep it private: whoever claims it first owns it.%s\n' "$FS_C_DIM" "$FS_C_0"
}

# fs_ui_claim: how to claim the feeder.
fs_ui_claim() {
    printf '  %s%s%s Sign in at %s%shttps://flightsurf.io/feeders%s and enter the UUID above.\n' \
        "$FS_C_ACC" "$FS_G_ARROW" "$FS_C_0" "$FS_C_ACC" "$FS_C_UL" "$FS_C_0"
}

# fs_ui_command LABEL COMMAND: a dim "LABEL  COMMAND" line; the command goes on
# its own line when both do not fit.
fs_ui_command() {
    if ((2 + 23 + ${#2} <= FS_UI_W)); then
        printf '  %s%-22s %s%s\n' "$FS_C_DIM" "$1" "$2" "$FS_C_0"
    else
        printf '  %s%s\n    %s%s\n' "$FS_C_DIM" "$1" "$2" "$FS_C_0"
    fi
}

# fs_dialog_width COLS: whiptail box width for a COLS-wide terminal: 78, or
# less on a narrow one (whiptail fails on a box wider than the screen).
fs_dialog_width() {
    local cols=$1
    [[ $cols =~ ^[0-9]+$ ]] || cols=80
    cols=$((cols - 2 < 78 ? cols - 2 : 78))
    echo $((cols >= 40 ? cols : 40))
}

# fs_dialog_height TEXT ROWS [WIDTH]: the height of a WIDTH-column (78)
# whiptail message box for TEXT: its lines, with long ones wrapped at WIDTH - 6
# columns (the usable width), plus the frame and button; at most ROWS - 2.
# Prints "HEIGHT fit", or "HEIGHT scroll" when the text needs scrolling.
fs_dialog_height() {
    local line n=0 rows=$2 max wrap=$((${3:-78} - 6))
    while IFS= read -r line; do
        n=$((n + (${#line} > wrap ? (${#line} + wrap - 1) / wrap : 1)))
    done <<<"$1"
    [[ $rows =~ ^[0-9]+$ ]] || rows=24
    max=$((rows > 12 ? rows - 2 : 10))
    n=$((n + 7))
    if ((n <= max)); then echo "$n fit"; else echo "$max scroll"; fi
}

# fs_read_uuid: this feeder's UUID, if its file holds a valid one.
fs_read_uuid() {
    local uuid
    uuid=$(tr -d '{}[:space:]' 2>/dev/null <"$(fs_uuid_path)") || return 1
    [[ $uuid =~ ^[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}$ ]] || return 1
    printf '%s\n' "$uuid"
}

# fs_mlat_result: "KIND TEXT" for the MLAT line, from the loaded CFG_* values.
fs_mlat_result() {
    case $(fs_mlat_state "${CFG_HAS_MLAT_ENABLED:-0}" "${CFG_MLAT_ENABLED-}" \
        "${CFG_USER-}" "${CFG_LATITUDE-}" "${CFG_LONGITUDE-}") in
        disabled) echo "off Off" ;;
        enabled)
            if systemctl is-active --quiet "$FS_MLAT_SERVICE"; then
                echo "ok Running"
            else
                echo "bad Failed: $FS_MLAT_SERVICE is not running"
            fi
            ;;
        *) echo "bad Off: settings need attention" ;;
    esac
}

# fs_status_report: what this machine can see, reported separately. Reads the
# config; waits FLIGHTSURF_STATUS_WINDOW seconds (30) for the message count.
# Returns 0 when the service runs, data rises and the server is connected.
# FS_STATUS_PRESENTATION=setup shows the setup result instead of the checklist.
fs_status_report() {
    local window=${FLIGHTSURF_STATUS_WINDOW:-30} data conn ok=0 state host secs waited=0 uuid
    local mode=${FS_STATUS_PRESENTATION-} sk st rk rt ck ct mk mt note=""
    fs_config_load "$FLIGHTSURF_CONFIG" &>/dev/null || true
    fs_style 1

    state=$(systemctl is-active "$FS_FEED_SERVICE" 2>/dev/null) || true
    if [[ $state != active ]]; then
        sk=bad st="Not running ($FS_FEED_SERVICE is ${state:-not installed})"
        ok=1
    elif ! fs_terms_check "${CFG_TERMS_ACCEPTED-}"; then
        sk=terms st="Running but NOT TRANSMITTING: terms not accepted"
        ok=1
    else
        sk=ok st=Running
        [[ $FS_TERMS_STATE != outdated ]] || note="New feeder terms are not accepted yet: sudo $FS_SETUP_COMMAND"
    fi

    if [[ $mode != setup ]]; then
        printf '  %sFlightSurf feeder status%s%s  (what this machine can see)%s\n\n' \
            "$FS_C_B" "$FS_C_0" "$FS_C_DIM" "$FS_C_0"
    fi
    if [[ $state == active ]]; then
        # On a terminal the progress line is replaced by the result.
        printf '  %sChecking the receiver data for %s s ...%s' "$FS_C_DIM" "$window" "$FS_C_0"
        if [[ -t 1 ]]; then printf '\r'; else printf '\n'; fi
        data=$(fs_receiver_data "$window") || ok=1
        [[ ! -t 1 ]] || printf '\e[K'
    else
        data=unknown
    fi
    case $data in
        detected*) rk=ok rt="Detected (${data#detected } messages from ${CFG_INPUT:-the decoder} in ${window} s)" ;;
        none) rk=bad rt="NOT detected: no messages from ${CFG_INPUT:-the decoder} in ${window} s"; ok=1 ;;
        *) rk=warn rt="Unknown: no statistics from the feed client yet"; ok=1 ;;
    esac

    # readsb reports connections every 10 s: give a fresh one that long.
    until conn=$(fs_server_connection "${CFG_TARGET-}"); do
        if [[ $state != active || $waited -ge ${FLIGHTSURF_STATUS_CONNECT_WAIT:-12} ]]; then
            ok=1
            break
        fi
        sleep 2
        waited=$((waited + 2))
    done
    case $conn in
        connected*)
            read -r _ host secs <<<"$conn"
            ck=ok ct="Connected to $host (for ${secs} s)"
            ;;
        disconnected) ck=bad ct="NOT connected: the feed client reports no connection" ;;
        *) ck=warn ct="Unknown: no connection report from the feed client yet" ;;
    esac
    read -r mk mt <<<"$(fs_mlat_result)"

    if [[ $mode == setup ]]; then
        fs_setup_result "$sk" "$st" "$rk" "$rt" "$ck" "$ct" "$mk" "$mt"
        return $ok
    fi
    fs_ui_row "${sk/terms/bad}" "Feed service" "$st"
    [[ -z $note ]] || printf '      %s%s%s\n' "$FS_C_WARN" "$note" "$FS_C_0"
    fs_ui_row "$rk" "Receiver data" "$rt"
    fs_ui_row "$ck" "FlightSurf connection" "$ct"
    fs_ui_row "$mk" "MLAT" "$mt"
    fs_ui_row warn "Server receipt" "Unconfirmed: check your feeder page"
    echo
    if uuid=$(fs_read_uuid); then
        printf '  %sUUID%s  %s%s%s   %sclaim at https://flightsurf.io/feeders%s\n' \
            "$FS_C_DIM" "$FS_C_0" "$FS_C_B" "$uuid" "$FS_C_0" "$FS_C_DIM" "$FS_C_0"
    else
        printf '  %sUUID%s  %sunavailable: run sudo %s%s\n' "$FS_C_DIM" "$FS_C_0" "$FS_C_BAD" "$FS_SHOW_UUID_COMMAND" "$FS_C_0"
    fi
    return $ok
}

# fs_setup_result SERVICE_KIND SERVICE_TEXT RECEIVER_KIND RECEIVER_TEXT
#                 SERVER_KIND SERVER_TEXT MLAT_KIND MLAT_TEXT
# Final installation result. Kinds are ok, bad, warn or off; the service kind
# "terms" means it runs but the terms are not accepted. The dialog is
# interactive only; the same result is always printed afterward so it remains
# visible and can be copied.
fs_setup_result() {
    local sk=$1 st=$2 rk=$3 rt=$4 ck=$5 ct=$6 mk=$7 mt=$8
    local title="FlightSurf setup complete" heading="SETUP COMPLETE" kind=ok intro next uuid uuid_kind=""
    local rows cols width body height fit scroll=()
    intro="FlightSurf is installed and sending data."
    next="Claim your feeder to confirm FlightSurf receives your data."
    if [[ $rk != ok ]]; then
        intro="FlightSurf is installed. Waiting for aircraft data."
        next="Make sure your decoder sends aircraft data to ${CFG_INPUT:-the configured data source}."
    fi
    if [[ $ck != ok ]]; then
        kind=bad
        intro="FlightSurf is installed but not connected to the FlightSurf server."
        next="Check your internet connection and FlightSurf server settings.
Run: sudo $FS_SETUP_COMMAND"
    fi
    if [[ $mk == bad ]]; then
        kind=bad
        next="Check the MLAT settings and logs:
sudo journalctl -u $FS_MLAT_SERVICE -n 20"
    fi
    if [[ $sk != ok ]]; then
        kind=bad
        intro="FlightSurf needs attention before it can send data."
        next="Check the feed service logs:
sudo journalctl -u $FS_FEED_SERVICE -n 20"
    fi
    if [[ $sk == terms ]]; then
        next="Review and accept the feeder terms:
sudo $FS_SETUP_COMMAND"
    fi
    if ! uuid=$(fs_read_uuid); then
        uuid="Unavailable: run sudo $FS_SHOW_UUID_COMMAND"
        uuid_kind=bad
        kind=bad
        next="Retrieve or check the feeder UUID:
sudo $FS_SHOW_UUID_COMMAND"
    fi
    if [[ $kind == bad ]]; then
        title="FlightSurf setup needs attention"
        heading="SETUP NEEDS ATTENTION"
    fi

    # fs_result_body: everything below the banner, in the current style.
    fs_result_body() {
        local first=1 line arrow_c=$FS_C_ACC
        [[ $kind == ok ]] || arrow_c=$FS_C_BAD
        printf '\n  %s\n\n' "$intro"
        fs_ui_row "${sk/terms/bad}" "Feed service" "$st"
        fs_ui_row "$rk" "Receiver data" "$rt"
        fs_ui_row "$ck" "FlightSurf connection" "$ct"
        fs_ui_row "$mk" "MLAT" "$mt"
        fs_ui_row warn "Server receipt" "Unconfirmed: claim your feeder to check"
        echo
        fs_ui_uuid_box "$uuid" "$uuid_kind"
        printf '\n  %sCLAIM YOUR FEEDER%s\n' "$FS_C_B" "$FS_C_0"
        fs_ui_claim
        printf '\n  %sNEXT STEP%s\n' "$FS_C_B" "$FS_C_0"
        while IFS= read -r line; do
            if ((first)); then
                printf '  %s%s%s %s\n' "$arrow_c" "$FS_G_ARROW" "$FS_C_0" "$line"
                first=0
            else
                printf '    %s\n' "$line"
            fi
        done <<<"$next"
        echo
        fs_ui_command "Check again any time:" "sudo $FS_STATUS_COMMAND"
        fs_ui_command "Show the UUID again:" "sudo $FS_SHOW_UUID_COMMAND"
    }

    if [[ -t 0 && -t 1 ]] && command -v whiptail >/dev/null; then
        # whiptail shows no colour; its title replaces the banner.
        fs_style plain
        cols=$(tput cols 2>/dev/null) || cols=80
        width=$(fs_dialog_width "$cols")
        FS_UI_W=$((width - 6))
        body=$(fs_result_body)
        body=${body#$'\n'}  # the dialog frame gives the top margin
        rows=$(tput lines 2>/dev/null) || rows=24
        # Scrolling only when the text does not fit: whiptail then focuses
        # the text, so OK is highlighted only without it.
        read -r height fit <<<"$(fs_dialog_height "$body" "$rows" "$width")"
        [[ $fit == fit ]] || scroll=(--scrolltext)
        whiptail --backtitle "FlightSurf Setup Script" --title "$title" \
            "${scroll[@]}" --msgbox "$body" "$height" "$width" || true
    fi
    fs_style 1
    echo
    fs_ui_banner "$kind" "$heading"
    fs_result_body
    fs_setup_hints "$rk"
}

# fs_setup_hints RECEIVER_KIND: after the result, where to get a decoder when
# none answers, or the optional web interface when data arrives.
fs_setup_hints() {
    local source=${CFG_INPUT:-127.0.0.1:30005}
    local interface=$FS_IPATH/git/install-or-update-interface.sh
    if [[ $1 != ok ]] && ! fs_decoder_reachable "$source"; then
        printf '\n  %sNO DECODER ANSWERS AT %s%s\n' "$FS_C_B" "$source" "$FS_C_0"
        if [[ -f /etc/fr24feed.ini || -f /etc/rb24.ini ]]; then
            echo "  FR24 or RB24 seems to run here: install a stand-alone decoder so data"
            echo "  is available on port 30005, for example with:"
        else
            echo "  If an SDR is connected but no ADS-B decoder is installed yet, use:"
        fi
        echo "    https://github.com/wiedehopf/adsb-scripts/wiki/Automatic-installation-for-readsb"
        fs_ui_command "Change data source:" "sudo $FS_SETUP_COMMAND"
    elif [[ $1 == ok && -f $interface ]]; then
        echo
        fs_ui_command "Web interface:" "sudo bash $interface"
    fi
}
