#!/usr/bin/env bash
#
# Waits for the RabbitMQ management API to answer.
#
# Usage: wait-for-broker-api.sh [attempts] [delay_s]
#
# Bounded deliberately.  The loop this replaces had no attempt limit, so a broker that never
# came back left the test container waiting forever and the CI job died on its own timeout
# instead of reporting a test failure.

set -uo pipefail

ATTEMPTS="${1:-60}"
DELAY="${2:-2}"
HOST="${DL_BROKER_HOST:-rabbit-broker}"
USER="${DRIPLINE_USER:-dripline}"
PASS="${DRIPLINE_PASSWORD:-dripline}"

for (( i = 1; i <= ATTEMPTS; ++i )); do
    if curl -fsS -u "${USER}:${PASS}" "http://${HOST}:15672/api/overview" > /dev/null 2>&1; then
        echo "The broker management API responded after $(( (i - 1) * DELAY )) s."
        exit 0
    fi
    sleep "${DELAY}"
done

echo "The broker management API at ${HOST}:15672 did not respond after $(( ATTEMPTS * DELAY )) s."
exit 1
