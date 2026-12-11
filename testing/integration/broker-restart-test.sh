#! /usr/bin/env bats
#
# Verifies that a dripline service reconnects to the broker on its own after the broker is
# restarted.  The driver script restarts the broker before this container starts.

setup_file() {
    load 'test_helper'
    # Bounded wait: the loop this replaces had no attempt cap, so a broker that never came
    # back hung the container until the CI job timed out rather than failing the test.
    wait_for_broker_api 60 2
}

setup() {
    load 'test_helper'
}

@test "the simple service reconnects to the broker after a restart" {
    local -i i

    # The service retries its connection on its own schedule, so poll rather than sleeping
    # a fixed amount and hoping.  dl_reply returns non-zero without failing the test when
    # no reply arrives, which is what makes the retry loop possible.
    for (( i = 0; i < 30; ++i )); do
        if dl_reply -t 5 cmd simple -s ping; then
            assert_rc 0
            assert_jq_true '.return_message | startswith("Hello, ")'
            return 0
        fi
        sleep 2
    done

    echo "The simple service did not answer a ping within 60 s of the broker restart."
    return 1
}

# A reconnected service must be fully usable, not merely answering pings: the queues and
# bindings have to be back too.
@test "the reconnected service still handles get and set" {
    dl_reply set simple 1234
    assert_rc 0

    dl_reply get simple
    assert_rc 0
    assert_jq_true '.payload.value == 1234'
}
