# Integration Tests

## Docker Container

This directory contains a Dockerfile that adds the utilities used in the integration testing (`bats`, `newman`, `jq`, `curl`) to the dripline-cpp image.
If you build the image, we recommend you tag the image with something like `ghcr.io/driplineorg/dripline-cpp:[version tag]-int-test`:

    > docker build --build-arg img_tag=[version tag]-dev -t ghcr.io/driplineorg/dripline-cpp:[version tag]-int-test .

## The Tests

There are two independent test suites, each with its own convenience script and Docker Compose extension file.

### DL Tests (`run-dl-tests.sh`)

This suite exercises broker setup and Dripline service functionality.  It uses `docker-compose-test.yaml` as the Docker Compose extension.

#### Broker Setup

The first tests run demonstrate that the RabbitMQ broker has been configured correctly once the services are connected.  We check that the expected exchanges, queues and bindings are in place by sending HTTP requests to the broker and validating the responses.  The `newman` CLI application is used to run a Postman collection.

The command to run the collection is:

    > newman run /path/to/rabbitmq_for_dl_collection.json

The broker address is the `broker_host` collection variable, which defaults to `rabbit-broker` for the Docker Compose environment.  To run it against a broker whose port 15672 is published on your host, override the variable instead of editing the JSON:

    > newman run rabbitmq_for_dl_collection.json --env-var broker_host=localhost

The collection covers both exchanges (`requests` and `alerts`) and every queue the mesh declares: `simple`, `osc_svc_hub`, `osc_svc_ep`, and the asynchronous children `in_phase`, `quadrature` and `iq`.  Binding assertions check set membership rather than array position, since the management API does not promise an order.  The `osc_svc_ep` bindings are the interesting ones: they are what distinguish synchronous children (which bind onto the parent service's queue) from asynchronous children (which get queues of their own).

#### Dripline Services

We test use of Dripline services by sending requests to those services and validating the results.  The tests are specified in `dl-tests.sh` and run with the [bats framework](https://bats-core.readthedocs.io/en/stable/index.html), using the assertion helpers in `test_helper.bash`.

Every test asserts the dripline **return code** carried by the reply, and asserts the payload wherever there is one.  Checking only the process exit code is not enough — see *Exit codes and assertions* below.  The suite covers:

* connectivity and all three authentication mechanisms, plus a wrong-password test so that the passing auth tests mean something
* `set`/`get` round trips against the simple service, for an integer and a string
* a multi-chunk round trip: a 12000-character value sent with `--max-payload 500` (about 25 request chunks, and a chunked reply on the way back), compared byte for byte
* the `save=` keyword argument, which writes the reply payload straight to a file
* the exit-code convention, including a warning code that deliberately exits 0
* error paths: unknown specifier, missing specifier, a client-side rejection, a timeout, a handler that throws, and a canceled agent
* the oscillator hub's specifier-dispatched get/set handlers
* the oscillator endpoints service's synchronous and asynchronous children
* a lockout round trip, which takes the key out of a reply payload and uses it in later requests

You can run the tests directly by executing the script inside the test container:

    > /path/to/dl-tests.sh

To run them against a mesh you started yourself, point the helpers at your own agent and broker:

    > DL_AGENT=/path/to/dl-agent DL_AGENT_EXTRA_ARGS="-b localhost" bats dl-tests.sh

#### Running the DL Tests

You can run the tests directly with `docker compose`:

    > IMG_TAG=[image tag] docker compose -p dlcpp-dl-tests -f docker-compose.yaml -f docker-compose-test.yaml up --abort-on-container-exit --exit-code-from test

Or you can use the convenience script, `run-dl-tests.sh`:

    > ./run-dl-tests.sh [image tag]

Container output is streamed live while the tests run.  If the suite fails, the script dumps the status and logs of every container in the project before tearing it down, which is where the service-side half of any failure will be.

---

### Broker-Restart Test (`run-broker-restart-test.sh`)

This suite verifies that Dripline services automatically reconnect to the broker after the broker is restarted.  It uses `docker-compose-broker-restart-test.yaml` as the Docker Compose extension.

The test sequence is:

1. Start the broker (`rabbit-broker`) and the simple service (`simple-service`), waiting until both report healthy.
2. Restart the broker with `docker compose restart rabbit-broker`.
3. Start the test container, which waits (with a bounded retry) for the broker's management API to come back.
4. Poll the simple service with pings until it answers, confirming it reconnected on its own.
5. Perform a `set`/`get` round trip, confirming the queues and bindings came back too and not just the connection.

The tests are specified in `broker-restart-test.sh`.

Note that the `test` service in this overlay deliberately depends on `simple-service` with `service_started`, **not** `service_healthy`.  Waiting for the service to report healthy would make Compose do the waiting that the test is supposed to be observing, and the test would pass without ever watching a reconnection.

#### Running the Broker-Restart Test

    > ./run-broker-restart-test.sh [image tag]

---

## Exit codes and assertions

`dl-agent`'s process exit code is the dripline return code divided by 100 (the "class" of the return code; see `executables/dl-agent.cc` and `documentation/source/dl_agent.rst`).  The consequence that matters for testing is that the five **warning** codes (1 through 5, including `warning_no_action_taken` and `warning_offline`, which means the message was never sent) all map to exit code **0**.

A test that checks only the exit code therefore passes for an operation that did nothing.  The `warning codes do not reach the exit code` test pins this down: unlocking an already-unlocked service returns `warning_no_action_taken` (1) and exits 0.

So the tests read the return code out of the reply instead.  `test_helper.bash` does this by running `dl-agent -qqq --json-print`, for one non-obvious reason:

* **The scarab logger writes to stdout, not stderr.**  `2>/dev/null` does not clean up the output, and `-vv` would bury the reply.  `-qqq` takes the logger threshold to `eFatal`, and dripline-cpp has no `LFATAL` calls, so nothing the logger emits reaches stdout.

The helper then selects the reply with `grep -m1 '^{'` rather than piping stdout straight into `jq`.  As of scarab 3.14.5 that is belt-and-braces — `-qqq --json-print` writes exactly one line — but it is worth keeping: it lets the suite run against an older scarab, where new loggers defaulted to `eTrace` and the TRACE/DEBUG lines emitted during static initialization appeared regardless of the requested verbosity, and it keeps a stray warning from one of the error-path tests from turning a clear assertion failure into a `jq` parse error.

## Test reports

Both `newman` and `bats` write JUnit XML into `results/[suite name]/` (mounted into the test container at `/root/results`).  In CI these are uploaded as the `integration-test-results` artifact, including on failure.  The directory is git-ignored.

## Implementation Notes

* Synchronizing containers
  * The broker's healthcheck uses `rabbitmq-diagnostics` (`check_running` and `check_port_connectivity`, the latter covering the management listener on 15672 as well as AMQP on 5672).  It deliberately does **not** use `curl`: the `rabbitmq:4-management` image does not contain `curl`, and because Docker runs `CMD-SHELL` with `/bin/sh` (dash), the bash-only `&>` in the previous check was parsed as `&` plus a null redirection, so that check reported healthy immediately and unconditionally.
  * Each dripline service has a healthcheck that sends it a ping with `dl-agent`.  A service that answers a ping has already declared and bound its queues, which is what both the topology assertions and the request tests need.  This replaces the `sleep 1` the test container used to rely on.
  * The `test` service uses the long `depends_on` form with `condition: service_healthy`.  The short list form means `service_started` only, which is why the old setup needed to sleep and guess.
  * The two oscillator containers have no mesh file and no auth environment, so their healthchecks repeat the broker and credential arguments from their `command`.  The three services are configured three different ways on purpose — that variety is part of what these tests cover — so please don't collapse them.
* Each suite runs in its own Compose project (`dlcpp-dl-tests`, `dlcpp-broker-restart`) so that neither can tear down the other's containers, and so the two can run concurrently.
* To include a test docker-compose extension, add a second `-f` argument, e.g.:
    > docker compose -f docker-compose.yaml -f docker-compose-test.yaml up
* Specify the docker image tag by setting an environment variable when you run, e.g.
    > IMG_TAG=v[version]-int-test docker compose -f docker-compose.yaml up
  * There's a default tag (`latest-int-test`), so if this isn't specified, everything should still run.  The default is the integration image rather than the plain one because the test container needs `bats`, `newman` and `jq`.
  * Set `DL_IMG_REPO` to use an image from somewhere other than `ghcr.io/driplineorg/dripline-cpp`.
* `healthcheck.start_interval` requires Docker 25 or newer.  On older versions the key is ignored and the healthchecks fall back to the regular `interval`, which only makes startup slower.
