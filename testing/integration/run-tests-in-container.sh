#!/usr/bin/env bash
#
# Runs a test suite inside the test container.
#
# Deliberately does NOT use "set -e": newman and bats must both run and both write their
# JUnit report even when the other one fails.  The previous "&&"-chained compose command
# skipped bats entirely whenever newman failed.
#
# Configured by the compose overlay through the environment:
#   DL_TEST_SUITE -- path to the bats file to run
#   DL_RUN_NEWMAN -- "true" to run the broker topology collection first
#   RESULTS_DIR   -- where to write JUnit reports (default /root/results)

set -uo pipefail

RESULTS="${RESULTS_DIR:-/root/results}"
SUITE="${DL_TEST_SUITE:-/root/dl-tests.sh}"
mkdir -p "${RESULTS}"

status=0

# Wait for the broker's management API before asserting anything about its topology.  The
# compose healthcheck already gates on the broker and the services, so this is a short
# backstop rather than the primary synchronization.
if ! /root/wait-for-broker-api.sh 30 2; then
    echo "The broker management API never became available; aborting."
    exit 1
fi

if [ "${DL_RUN_NEWMAN:-false}" = "true" ]; then
    echo "=== Broker topology (newman) ==="
    newman run /root/rabbitmq_for_dl_collection.json \
        --env-var "broker_host=${DL_BROKER_HOST:-rabbit-broker}" \
        -r cli,junit \
        --reporter-junit-export "${RESULTS}/newman-junit.xml" || status=1
fi

echo "=== Dripline tests (bats): ${SUITE} ==="
bats --report-formatter junit --output "${RESULTS}" "${SUITE}" || status=1

# The results directory is a bind mount owned by root inside the container; make sure the
# host user that collects the artifacts can read what we wrote.
chmod -R a+rX "${RESULTS}" 2>/dev/null || true

exit "${status}"
