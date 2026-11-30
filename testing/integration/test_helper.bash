# shellcheck shell=bash
#
# test_helper.bash
#
# Assertion helpers for the dripline-cpp integration tests.
#
# Deliberately dependency-free: bash and jq only, no bats-support/bats-assert.  The
# assertions we need are dripline-specific (return codes, reply payloads), so a general
# assertion library would not carry much of the weight anyway.
#
# IMPORTANT -- why -qqq and why the grep:
#   The scarab logger writes to STDOUT, not stderr, so "2>/dev/null" does not clean up the
#   output and "-vv" would bury the reply.  "-qqq" takes the logger threshold to eFatal, and
#   there are no LFATAL calls in dripline-cpp, so nothing the logger emits reaches stdout.
#
#   The grep is belt-and-braces.  With scarab 3.14.5 or newer, "-qqq --json-print" writes
#   exactly one line -- the reply -- and could be piped straight into jq.  Older scarab
#   defaulted new loggers to eTrace (Scarab_LOGGER_DEFAULT_THRESHOLD), so the TRACE/DEBUG
#   lines emitted during static initialization and by signal_handler, before CLI11 parses
#   the command line and lowers the threshold, appeared no matter what was asked for.
#   Selecting the reply by its leading "{" costs nothing, keeps the suite working against
#   an older scarab, and keeps a stray warning from one of the error-path tests from
#   turning a clear assertion failure into a jq parse error.

# The agent under test, and the arguments used on every call.  Both are overridable so that
# the suite can be run outside the compose mesh, e.g.
#   DL_AGENT=/path/to/dl-agent DL_AGENT_EXTRA_ARGS="-b localhost" bats dl-tests.sh
: "${DL_AGENT:=dl-agent}"

# Kept as a single array that always holds at least -qqq.  Expanding an empty array with
# "${arr[@]}" is an unbound-variable error under `set -u` in bash before 4.4, and
# DL_AGENT_EXTRA_ARGS is normally empty (it is only set for runs outside the mesh).
DL_AGENT_ARGS=( -qqq )
if [ -n "${DL_AGENT_EXTRA_ARGS:-}" ]; then
    # Deliberately unquoted: the variable carries several words, e.g. "-b localhost".
    # shellcheck disable=SC2206
    DL_AGENT_ARGS+=( ${DL_AGENT_EXTRA_ARGS} )
fi

# Scratch directory: bats sets BATS_TEST_TMPDIR per test; fall back for direct use.
dl_tmpdir() {
    if [ -n "${BATS_TEST_TMPDIR:-}" ]; then
        printf '%s' "${BATS_TEST_TMPDIR}"
    else
        : "${DL_FALLBACK_TMPDIR:=$( mktemp -d )}"
        printf '%s' "${DL_FALLBACK_TMPDIR}"
    fi
}

# dl_diagnostics -- print everything needed to understand a failure.
# At -qqq there is no log output to show, so show the command and the raw stdout; the
# driver script dumps the service-side logs, which is where the rest of the story lives.
dl_diagnostics() {
    echo "--- dripline agent call failed ---"
    echo "  command: ${DL_AGENT} ${DL_AGENT_ARGS[*]} ${dl_args[*]}"
    echo "  exit:    ${dl_exit}"
    echo "  stdout:  <${dl_out}>"
    if [ -n "${dl_json:-}" ]; then
        echo "  reply:   ${dl_json}"
    fi
}

# dl_reply <dl-agent args...>
#   Send a request and capture the reply.  Sets:
#     dl_exit -- the dl-agent process exit code
#     dl_out  -- everything dl-agent wrote to stdout
#     dl_json -- the reply as a single line of JSON
#     dl_rc   -- the dripline return code from the reply
#   Returns non-zero if no parseable reply was produced, so callers may either let the
#   test fail or retry (see broker-restart-test.sh).
dl_reply() {
    dl_args=( "$@" )
    dl_exit=0
    dl_json=""
    dl_rc=""
    dl_out="$( "${DL_AGENT}" "${DL_AGENT_ARGS[@]}" --json-print "$@" 2>&1 )" || dl_exit=$?

    dl_json="$( printf '%s\n' "${dl_out}" | grep -m1 '^{' )" || true
    if [ -z "${dl_json}" ]; then
        echo "dl_reply: no reply JSON found in the agent output"
        dl_diagnostics
        return 1
    fi

    if ! dl_rc="$( printf '%s' "${dl_json}" | jq -e -r '.return_code' 2>/dev/null )"; then
        echo "dl_reply: the reply JSON has no return_code (truncated or malformed?)"
        dl_diagnostics
        return 1
    fi

    return 0
}

# dl_run <dl-agent args...>
#   For calls where no reply is expected (or where the reply is deliberately not parsed,
#   e.g. a client-side rejection or a timeout).  Sets dl_exit and dl_out only.
dl_run() {
    dl_args=( "$@" )
    dl_exit=0
    dl_json=""
    dl_out="$( "${DL_AGENT}" "${DL_AGENT_ARGS[@]}" "$@" 2>&1 )" || dl_exit=$?
    return 0
}

# assert_rc <expected dripline return code>
assert_rc() {
    if [ "${dl_rc}" != "$1" ]; then
        echo "assert_rc: expected return code <$1>, got <${dl_rc}>"
        dl_diagnostics
        return 1
    fi
}

# assert_exit <expected process exit code>
assert_exit() {
    if [ "${dl_exit}" != "$1" ]; then
        echo "assert_exit: expected exit code <$1>, got <${dl_exit}>"
        dl_diagnostics
        return 1
    fi
}

# assert_jq <jq filter> <expected string>
#   Compares as strings; use assert_jq_true for numeric comparisons, since the JSON writer
#   renders doubles in a form ("2.0") that does not compare equal to the obvious literal.
assert_jq() {
    local t_got
    t_got="$( printf '%s' "${dl_json}" | jq -j -r "$1" 2>/dev/null )"
    if [ "${t_got}" != "$2" ]; then
        echo "assert_jq: filter <$1> gave <${t_got}>, expected <$2>"
        dl_diagnostics
        return 1
    fi
}

# assert_jq_true <jq boolean filter>
assert_jq_true() {
    if ! printf '%s' "${dl_json}" | jq -e "$1" >/dev/null 2>&1; then
        echo "assert_jq_true: filter <$1> was not true"
        dl_diagnostics
        return 1
    fi
}

# assert_no_reply
#   Asserts that nothing that looks like a reply was printed.  Used by the tests that
#   exercise client-side rejections, where dl-agent must fail before sending anything.
assert_no_reply() {
    if printf '%s\n' "${dl_out}" | grep -q '^{'; then
        echo "assert_no_reply: a reply was printed but none was expected"
        dl_diagnostics
        return 1
    fi
}

# wait_for_broker_api [attempts] [delay_s]
#   Bounded wait on the RabbitMQ management API.  Bounded deliberately: the loop this
#   replaces had no cap, so a broker that never came back hung the container until the CI
#   job timed out instead of reporting a failure.
wait_for_broker_api() {
    local -i t_attempts="${1:-60}"
    local -i t_delay="${2:-2}"
    local t_host="${DL_BROKER_HOST:-rabbit-broker}"
    local t_user="${DRIPLINE_USER:-dripline}"
    local t_pass="${DRIPLINE_PASSWORD:-dripline}"
    local -i i

    for (( i = 1; i <= t_attempts; ++i )); do
        if curl -fsS -u "${t_user}:${t_pass}" "http://${t_host}:15672/api/overview" > /dev/null 2>&1; then
            return 0
        fi
        sleep "${t_delay}"
    done

    echo "wait_for_broker_api: the broker management API at ${t_host}:15672 did not respond after $(( t_attempts * t_delay )) s"
    return 1
}
