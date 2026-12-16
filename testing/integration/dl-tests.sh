#! /usr/bin/env bats
#
# Dripline service integration tests.
#
# Every test asserts the dripline return code carried by the reply, and where there is a
# payload it asserts the payload too.  Asserting only the process exit code is not enough:
# dl-agent's exit code is the dripline return code divided by 100 (see dl-agent.cc), so the
# five warning codes all collapse to exit 0.  The "warning codes do not reach the exit
# code" test below pins that behaviour down rather than leaving it as a trap.
#
# Tests that mutate service state are ordered so that they do not disturb each other, and
# the lockout test comes last.  "cmd simple -s error" lives in its own file because the
# unhandled exception it raises shuts the service down.

setup() {
    load 'test_helper'
}

#
# Connectivity and authentication
#

@test "ping simple" {
    dl_reply cmd simple -s ping
    assert_rc 0
    assert_exit 0
    assert_jq_true '.return_message | startswith("Hello, ")'
}

@test "user/pass on CL" {
    dl_reply -u dripline --password dripline cmd simple -s ping
    assert_rc 0
}

@test "user on CL/pass in file" {
    dl_reply -u dripline --password-file /dl_pw.txt cmd simple -s ping
    assert_rc 0
}

@test "auth file" {
    dl_reply --auth-file /auths.json cmd simple -s ping
    assert_rc 0
}

# Without this, the three tests above prove only that dl-agent runs -- not that the broker
# is actually enforcing the credentials it was given.
#
# rmqcpp retries a rejected connection with backoff indefinitely, so the agent is told to
# give up after one connection attempt.  `timeout` stays as a backstop: with -k it follows
# SIGTERM with SIGKILL, so that an agent that does not exit cannot hang the whole suite
# (without -k, `timeout` waits forever for a child that ignores SIGTERM).  The assertions
# below hold for any non-zero exit, whether from the agent giving up or from the backstop.
@test "wrong password never succeeds" {
    local t_rc=0
    timeout -k 5 60 "${DL_AGENT}" "${DL_AGENT_ARGS[@]}" \
        --max-connection-attempts 1 \
        -u dripline --password definitely-not-the-password \
        cmd simple -s ping > "${BATS_TEST_TMPDIR}/wrong-password.out" 2>&1 || t_rc=$?

    [ "${t_rc}" -ne 0 ]
    run grep -c '^{' "${BATS_TEST_TMPDIR}/wrong-password.out"
    [ "${output}" -eq 0 ]
}

#
# Get/set round trips against the simple service
#

@test "set/get round-trip, integer" {
    dl_reply set simple 500
    assert_rc 0

    dl_reply get simple
    assert_rc 0
    assert_jq_true '.payload.value == 500'
}

@test "set/get round-trip, string" {
    dl_reply set simple "hello dripline"
    assert_rc 0

    dl_reply get simple
    assert_rc 0
    assert_jq '.payload.value' "hello dripline"
}

# A 12000-character value sent with --max-payload 500 is split into ~25 AMQP chunks on the
# way out, and the reply carrying it back exceeds the service's 10000-byte payload limit, so
# it is chunked too.  Asserting the exact bytes is the point: a chunking bug that reorders
# or truncates would otherwise be invisible.
@test "multi-chunk set/get round-trip preserves the payload exactly" {
    local t_expected="${BATS_TEST_TMPDIR}/expected.txt"
    local t_got="${BATS_TEST_TMPDIR}/got.txt"

    python3 -c "import sys; sys.stdout.write('x' * 12000)" > "${t_expected}"

    dl_reply --max-payload 500 set simple "$( cat "${t_expected}" )"
    assert_rc 0

    # --json-print truncates the printed message at 5000 characters (agent.cc), so the reply
    # cannot be read from stdout.  "save" writes the payload to a file untruncated.
    local t_saved="${BATS_TEST_TMPDIR}/saved.json"
    dl_run --suppress-output get simple "save=${t_saved}"
    assert_exit 0

    # -j so that jq does not append a newline that cmp would then object to
    jq -j -r '.value' "${t_saved}" > "${t_got}"
    [ "$( wc -c < "${t_got}" )" -eq 12000 ]
    cmp "${t_got}" "${t_expected}"
}

# The reply payload can also be written straight to a file with the "save" keyword
# argument.  Nothing else covers that path, and it is the only way to recover a payload
# that is too large to print (the agent truncates printed messages at 5000 characters).
@test "save keyword argument writes the reply payload to a file" {
    local t_file="${BATS_TEST_TMPDIR}/reply.json"

    dl_reply set simple "saved value"
    assert_rc 0

    dl_run --suppress-output get simple "save=${t_file}"
    assert_exit 0
    [ -s "${t_file}" ]
    [ "$( jq -j -r '.value' "${t_file}" )" = "saved value" ]
}

#
# The exit-code convention
#

# Unlocking a service that is already unlocked returns warning_no_action_taken (1), and
# 1/100 == 0, so the process exit code is 0.  A test that checked only the exit code would
# pass here while nothing happened -- which is exactly the false positive this suite is
# meant to rule out.
@test "warning codes do not reach the exit code" {
    dl_reply cmd simple -s unlock
    assert_rc 1
    assert_exit 0
    assert_jq '.return_message' "Already unlocked"
}

@test "return code classes map onto exit codes" {
    dl_reply cmd simple -s ping
    assert_rc 0
    assert_exit 0

    dl_reply cmd simple -s not-a-real-command
    assert_rc 310
    assert_exit 3
}

#
# Error paths
#

@test "cmd with no specifier is rejected" {
    dl_reply cmd simple
    assert_rc 310
}

# The handler throws a std::runtime_error.  endpoint::on_request_message replies with
# unhandled_exception and rethrows; service and receiver both catch it, so the service
# survives -- the ping afterwards is what pins that down.
@test "an exception in a handler replies and leaves the service running" {
    dl_reply cmd simple -s error
    assert_rc 999
    assert_exit 9
    assert_jq_true '.return_message | contains("this is only a test")'

    dl_reply cmd simple -s ping
    assert_rc 0
}

# Rejected by the agent before anything is sent, so there is no reply at all.
@test "set with no value is rejected by the agent" {
    dl_run set simple
    assert_exit 4
    assert_no_reply
}

@test "a request to a nonexistent service times out" {
    dl_run -t 3 get no-such-service
    assert_exit 4
    assert_no_reply
}

# Before the fix in agent.cc this exited 0: a canceled wait was reported as success, so an
# agent that never received a reply looked like a passing test.
@test "a canceled agent does not report success" {
    "${DL_AGENT}" "${DL_AGENT_ARGS[@]}" -t 30 get no-such-service > /dev/null 2>&1 &
    local t_pid=$!
    sleep 3
    kill -INT "${t_pid}"

    local t_rc=0
    wait "${t_pid}" || t_rc=$?
    [ "${t_rc}" -eq 4 ]
}

#
# Oscillator hub: handlers dispatched by specifier
#

@test "oscillator hub set/get round-trip" {
    dl_reply set osc_svc_hub -s frequency 42.5
    assert_rc 0

    dl_reply get osc_svc_hub -s frequency
    assert_rc 0
    assert_jq_true '.payload.value == 42.5'
}

@test "oscillator hub in-phase value is in range" {
    dl_reply set osc_svc_hub -s amplitude 2
    assert_rc 0

    dl_reply get osc_svc_hub -s in-phase
    assert_rc 0
    assert_jq_true '.payload.value | type == "number"'
    assert_jq_true '.payload.value > -2.0001 and .payload.value < 2.0001'
}

@test "oscillator hub iq returns a pair" {
    dl_reply get osc_svc_hub -s iq
    assert_rc 0
    assert_jq_true '.payload.value | type == "array" and length == 2'
}

@test "oscillator hub rejects an unknown specifier" {
    dl_reply get osc_svc_hub -s not-a-real-thing
    assert_rc 303
}

# hub::do_get_request used to call front() on the specifier deque without checking that it
# was non-empty, which is undefined behaviour rather than an error reply.
@test "oscillator hub rejects a missing specifier" {
    dl_reply get osc_svc_hub
    assert_rc 310
}

#
# Oscillator endpoints: child endpoints of a service
#

# A synchronous child, reached through the parent service's queue.
@test "oscillator endpoint set/get round-trip" {
    dl_reply set frequency 7.5
    assert_rc 0

    dl_reply get frequency
    assert_rc 0
    assert_jq_true '.payload.value == 7.5'
}

# An asynchronous child, which has a queue of its own but shares the parent's oscillator.
@test "oscillator async endpoint shares the parent state" {
    dl_reply set amplitude 3
    assert_rc 0

    dl_reply get in_phase
    assert_rc 0
    assert_jq_true '.payload.value | type == "number"'
    assert_jq_true '.payload.value > -3.0001 and .payload.value < 3.0001'
}

@test "oscillator async endpoint iq returns a pair" {
    dl_reply get iq
    assert_rc 0
    assert_jq_true '.payload.value | type == "array" and length == 2'
}

#
# Lockout: round-trips a value out of a reply payload and back into a request.
# Last, because it changes whether the service accepts other requests.
#

teardown_file() {
    load 'test_helper'
    # Make sure a failure part-way through cannot leave the service locked.
    dl_run cmd simple -s unlock force=true || true
}

@test "lockout round-trip" {
    dl_reply get simple -s is-locked
    assert_rc 0
    assert_jq_true '.payload.is_locked == false'

    dl_reply cmd simple -s lock
    assert_rc 0
    local t_key
    t_key="$( printf '%s' "${dl_json}" | jq -j -r '.payload.key' )"
    [ -n "${t_key}" ]

    dl_reply get simple -s is-locked
    assert_jq_true '.payload.is_locked == true'

    dl_reply set simple 1
    assert_rc 307

    dl_reply set simple 7 -k "${t_key}"
    assert_rc 0

    dl_reply cmd simple -s unlock -k "${t_key}"
    assert_rc 0

    dl_reply get simple -s is-locked
    assert_jq_true '.payload.is_locked == false'
}
