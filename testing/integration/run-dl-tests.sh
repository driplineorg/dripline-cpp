#! /usr/bin/env bash
#
# Runs the dripline integration test suite: broker topology assertions (newman) followed by
# the service request tests (bats).
#
# Usage:
#   ./run-dl-tests.sh [image tag]
#
# The image tag defaults to latest-int-test.  Set DL_IMG_REPO to test an image from a
# repository other than ghcr.io/driplineorg/dripline-cpp.
#
# Container output is streamed live.  On failure, all container logs and statuses are dumped
# and the compose project is torn down (see lib/common.sh).

set -euo pipefail

# shellcheck source=lib/common.sh
. "$( dirname -- "${BASH_SOURCE[0]}" )/lib/common.sh"

suite_setup dl-tests docker-compose-test.yaml "${1:-}"

compose build
compose up --abort-on-container-exit --exit-code-from test
