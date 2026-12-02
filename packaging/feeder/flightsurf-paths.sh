#!/bin/bash
# shellcheck disable=SC2034 # read by flightsurf-lib.sh, which sources this
# Paths of the Debian package (flightsurf-feeder). flightsurf-lib.sh sources
# this file when it sits next to it; the script install has no such file.
FS_PACKAGED=1
FS_IPATH=/usr/lib/flightsurf-feeder
FLIGHTSURF_CONFIG=${FLIGHTSURF_CONFIG:-/etc/flightsurf/feeder.conf}
FS_STATE_DIR=${FS_STATE_DIR:-/var/lib/flightsurf}
FS_UUID_DEFAULT=/var/lib/flightsurf/flightsurf-uuid
FS_FEED_BIN=/usr/lib/flightsurf-readsb/readsb
FS_MLAT_BIN=/usr/lib/flightsurf-mlat-client/mlat-client
FS_MLAT_INSTALL_HINT="install it with: sudo apt install flightsurf-mlat-client"
FS_SETUP_COMMAND="flightsurf-feeder setup"
FS_SHOW_UUID_COMMAND="flightsurf-feeder show-uuid"
FS_STATUS_COMMAND="flightsurf-feeder status"
FS_REGENERATE_UUID_COMMAND="flightsurf-feeder create-uuid --regenerate"
