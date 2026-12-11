# shellcheck shell=bash
#
# common.sh -- shared driver logic for the integration test suites.
#
# Both suites previously carried their own copy of this logic, and their own copy of the
# same bugs, so it lives in one place now.
#
# What the previous drivers got wrong, and what is done differently here:
#   * "docker wait <hardcoded container name>" followed by
#     "[ -z ${TEST_EXIT_CODE+x} ]" -- which tests whether the variable is SET, not whether
#     it is non-empty, and is therefore always false.  An empty "docker wait" then ran
#     "[ "" -ne 0 ]", which bash reports as an error and the "if" treats as false, so the
#     script printed "Tests Passed" and exited 0.  That whole block is gone: compose's
#     --exit-code-from already reports the test container's status.
#   * The failure path exited before dumping logs and before cleaning up, so the log dump
#     was unreachable and containers leaked.  Cleanup and log dumping now run from an EXIT
#     trap, so they happen on every path.
#   * Cleanup ran "docker compose" without the overlay -f arguments, so it never removed
#     the "test" service, which only the overlays define.  All compose calls now go through
#     the compose() wrapper, which always passes both files.
#   * Both suites shared one compose project name, so each could tear down the other's
#     containers.  Each suite now has its own project.

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

INT_DIR="$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )/.." && pwd )"

# suite_setup <suite name> <overlay compose file> [image tag]
suite_setup() {
    SUITE_NAME="$1"
    SUITE_OVERLAY="$2"
    SUITE_TAG="${3:-}"

    if [ -z "${SUITE_TAG}" ]; then
        SUITE_TAG="latest-int-test"
        printf 'No image tag given; using the default <%s>.\n' "${SUITE_TAG}"
    fi

    # Fail fast on a malformed tag rather than letting compose fall back to a default and
    # quietly test an image that is not the one just built.
    if ! [[ "${SUITE_TAG}" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]]; then
        printf "${RED}Invalid image tag: <%s>${NC}\n" "${SUITE_TAG}" >&2
        exit 2
    fi

    COMPOSE_PROJECT="dlcpp-${SUITE_NAME}"
    export IMG_TAG="${SUITE_TAG}"
    export DL_IMG_REPO="${DL_IMG_REPO:-ghcr.io/driplineorg/dripline-cpp}"
    export RESULTS_HOST_DIR="${INT_DIR}/results/${SUITE_NAME}"

    rm -rf "${RESULTS_HOST_DIR}"
    mkdir -p "${RESULTS_HOST_DIR}"

    printf 'Suite <%s>, image <%s:%s>, compose project <%s>.\n' \
        "${SUITE_NAME}" "${DL_IMG_REPO}" "${IMG_TAG}" "${COMPOSE_PROJECT}"

    trap suite_on_exit EXIT
    trap 'exit 130' HUP INT QUIT PIPE
    trap 'exit 143' TERM
}

# All compose invocations go through this, so that cleanup and log dumping see exactly the
# same set of services that "up" created.
compose() {
    docker compose -p "${COMPOSE_PROJECT}" \
        -f "${INT_DIR}/docker-compose.yaml" \
        -f "${INT_DIR}/${SUITE_OVERLAY}" "$@"
}

suite_on_exit() {
    local t_rc=$?   # must be the first statement, before anything else overwrites $?
    trap - EXIT

    if [ "${t_rc}" -eq 0 ]; then
        printf "${GREEN}%s: tests passed${NC}\n" "${SUITE_NAME}"
    else
        printf "${RED}%s: tests FAILED (exit %d)${NC}\n" "${SUITE_NAME}" "${t_rc}"
        echo "--- container status ---"
        compose ps -a || true
        echo "--- container logs ---"
        compose logs --no-color --timestamps || true
    fi

    compose down --volumes --remove-orphans --timeout 10 > /dev/null 2>&1 || true

    exit "${t_rc}"
}
