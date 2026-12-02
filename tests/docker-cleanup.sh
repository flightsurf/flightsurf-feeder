#!/bin/bash
# shellcheck disable=SC2034 # FS_DOCKER_LABEL is used by the scripts that source this
# Docker cleanup for the test scripts (sourced). Every container a test run
# starts carries the label of this run ("${FS_DOCKER_LABEL[@]}" in docker run);
# fs_docker_cleanup removes exactly those containers and their anonymous
# volumes, and is called from the scripts' EXIT trap, so it also runs on
# failure. Containers of other projects are never touched. The tests create
# no networks or named volumes.
FS_TEST_RUN="flightsurf-feeder-test-$$-$RANDOM"
FS_DOCKER_LABEL=(--label "flightsurf.test.run=$FS_TEST_RUN")

fs_docker_cleanup() {
    local ids
    ids=$(docker ps -aq --filter "label=flightsurf.test.run=$FS_TEST_RUN" 2>/dev/null) || return 0
    # shellcheck disable=SC2086 # one id per word
    [[ -z $ids ]] || docker rm -f -v $ids >/dev/null 2>&1 || true
}

# fs_docker_check_clean: fails when a container of this run is still there.
fs_docker_check_clean() {
    fs_docker_cleanup
    if [[ -n $(docker ps -aq --filter "label=flightsurf.test.run=$FS_TEST_RUN") ]]; then
        echo "ERROR: test containers of run $FS_TEST_RUN were left behind" >&2
        return 1
    fi
}

# fs_remove_work DIR [IMAGE PLATFORM]: removes DIR. On Linux, containers leave
# root-owned files in a bind-mounted DIR that the user cannot delete; those are
# removed as root in a container of IMAGE (one this run built) first.
fs_remove_work() {
    local dir=$1 image=${2-} platform=${3-}
    [[ -d $dir ]] || return 0
    rm -rf -- "$dir" 2>/dev/null && return 0
    if [[ -n $image ]] && docker image inspect "$image" &>/dev/null; then
        docker run "${FS_DOCKER_LABEL[@]}" --rm ${platform:+--platform "$platform"} \
            -v "$dir:/work" "$image" find /work -mindepth 1 -delete >/dev/null 2>&1 || true
    fi
    rm -rf -- "$dir"
}
