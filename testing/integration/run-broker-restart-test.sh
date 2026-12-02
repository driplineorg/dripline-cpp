#! /usr/bin/env bash
#
# Runs the broker-restart test suite: brings up the broker and the simple service, restarts
# the broker, and then checks that the service reconnects on its own.
#
# Usage:
#   ./run-broker-restart-test.sh [image tag]
#
# The image tag defaults to latest-int-test.  Set DL_IMG_REPO to test an image from a
# repository other than ghcr.io/driplineorg/dripline-cpp.

set -euo pipefail

# shellcheck source=lib/common.sh
. "$( dirname -- "${BASH_SOURCE[0]}" )/lib/common.sh"

suite_setup broker-restart docker-compose-broker-restart-test.yaml "${1:-}"

compose build

# --wait blocks until both services report healthy, which is what the old "sleep 5" was
# standing in for.  Here we DO want to wait for the initial connection: the reconnection is
# what the test observes, so the service has to be properly up first.
compose up -d --wait --wait-timeout 180 rabbit-broker simple-service

# Restart the broker.  simple-service will lose its connection and retry on its own.
compose restart --timeout 10 rabbit-broker

compose up --abort-on-container-exit --exit-code-from test test
