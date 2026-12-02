#!/bin/bash
# Runs every check in a Debian bookworm image (the same steps as CI): the
# ShellCheck lint, unit tests (awk is mawk there), and integration tests in a
# systemd container. Needs Docker.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=tests/docker-cleanup.sh
source tests/docker-cleanup.sh

IMAGE=flightsurf-feeder-test
docker build -q -t "$IMAGE" tests >/dev/null

echo "== ShellCheck (warnings and errors in all scripts; every level in new files)"
FILES=$(git ls-files --cached --others --exclude-standard '*.sh' '*.bats' tests/helpers/whiptail \
    packaging/feeder/flightsurf-feeder 'debian/*.postinst' 'debian/*.prerm' 'debian/*.postrm')
# Files added or rewritten for safe reconfiguration pass at every level; the
# older scripts at warning level (their remaining notes are style only).
STRICT="install.sh scripts/flightsurf-lib.sh scripts/flightsurf-mlat.sh scripts/flightsurf-feed.sh configure.sh setup.sh create-uuid.sh \
    scripts/second-mlat.sh scripts/show-uuid.sh scripts/status.sh uninstall.sh \
    tests/run.sh tests/docker-cleanup.sh tests/helpers/whiptail tests/integration/prepare.sh tests/unit/*.bats tests/integration/*.bats \
    packaging/*.sh packaging/rpm/*.sh packaging/repository/*.sh packaging/raspios/*.sh packaging/feeder/flightsurf-feeder packaging/feeder/*.sh debian/*.postinst debian/*.prerm debian/*.postrm tests/packages/*.sh tests/packages/*.bats"
# shellcheck disable=SC2086 # one file name per word
docker run "${FS_DOCKER_LABEL[@]}" --rm -v "$PWD:/src:ro" -w /src "$IMAGE" shellcheck -x -S warning $FILES
# shellcheck disable=SC2086
docker run "${FS_DOCKER_LABEL[@]}" --rm -v "$PWD:/src:ro" -w /src "$IMAGE" bash -c "shellcheck -x $STRICT"
echo "ok"

echo "== unit tests"
docker run "${FS_DOCKER_LABEL[@]}" --rm -v "$PWD:/src:ro" -w /src "$IMAGE" bats tests/unit

echo "== integration tests (systemd container)"
cid=$(docker run "${FS_DOCKER_LABEL[@]}" -d --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
    --tmpfs /run --tmpfs /run/lock --tmpfs /etc/default:size=256k \
    -v "$PWD:/src:ro" "$IMAGE")
trap fs_docker_cleanup EXIT
for _ in $(seq 30); do
    state=$(docker exec "$cid" systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
done
docker exec "$cid" bash /src/tests/integration/prepare.sh
docker exec "$cid" bats /src/tests/integration
# No container of this run may be left behind.
fs_docker_check_clean
