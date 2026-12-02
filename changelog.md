# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Types of changes: Added, Changed, Deprecated, Removed, Fixed, Security

## [Unreleased]

### Added

- Non-Docker builds are documented; see `documentation/source/building.rst`.

### Changed

- Replaced SimpleAmqpClient with rmqcpp (Bloomberg) as the AMQP backend.
  - `concurrent_receiver` renamed to `message_dispatcher`; extracted into `library/message_dispatcher.hh` / `library/message_dispatcher.cc`.
  - `listener` and `listener_receiver` classes deleted; Consumer lifecycle absorbed into `message_dispatcher`.
  - Message delivery is now callback-based (rmqcpp thread pool); dripline-cpp no longer manages listener or receiver threads.
  - Stale incomplete multi-chunk messages are lazily evicted after `single_message_wait_ms` ms.
  - `core::send()` no longer accepts an `amqp_channel_ptr` parameter (breaking API change).
  - `receiver::wait_for_reply()` now uses a `std::future` instead of a polling loop.
  - rmqcpp and the BDE libraries it is built on have no system packages, so they are built from
    pinned sources by the new `install_dependencies.sh` script. Boost, OpenSSL, zlib, and zstd are
    new system-package requirements, and CMake 3.25 is needed to build those two from source.
- The Docker build is split between two Docker files: Dockerfile.deps and Dockerfile, with the former containing all dependencies.
- All GHA workflow jobs that involve docker builds now use cacheing to speed up builds.
- Build-and-push GHA workflow jobs now use the GitHub Builder architecture and split the arm64 and amd64 builds across different runners.

### Removed

- `library/listener.hh` and `library/listener.cc` (deleted).
- `external/SimpleAmqpClient/` submodule (deleted).

### Fixed

- `dl-agent` no longer reports success when it is canceled (e.g. with ctrl-c) while waiting for a reply; it now exits with a client error, since no reply was received.  **Note:** this changes the exit code of an interrupted `dl-agent` from 0 to 4.
- `dl-agent --json-print` no longer truncates its output at 5000 characters, which silently produced invalid JSON for larger replies (and dropped the `return_code`, which is serialized after the payload).
- `--loop-timeout-ms` and `--message-wait-ms` are now registered correctly in `add_service_options`; two missing commas meant the option name and the config address were concatenated, so neither option could be used.
- `hub::do_get_request`, `do_set_request` and `do_cmd_request` no longer call `front()` on an empty specifier, which was undefined behavior.  A request with no specifier now gets an `invalid_specifier` reply.
- The integration tests' broker healthcheck actually checks the broker now.  It used bash's `&>` in a `CMD-SHELL` check, which `/bin/sh` (dash) parses as `&` plus a null redirection, so it reported healthy immediately and unconditionally; it also used `curl`, which is not present in the `rabbitmq:4-management` image.  It now uses `rabbitmq-diagnostics`.
- The integration test driver scripts no longer report "Tests Passed" when the test container's exit code cannot be determined, and they now dump container logs and clean up on the failure path (previously both were unreachable).
- `oscillator_ep_amplitude::do_set_request` replied with "Frequency set".

### Changed

- The integration tests now assert dripline return codes and reply payloads rather than only the exit code of `dl-agent`.  Because warning return codes (1-5) all map to exit code 0, the previous tests passed for operations that did nothing.  See `testing/integration/README.md`.
- The `simple_service` example now stores the value it is set to and returns it from a get request, instead of replying with a fixed message and holding no state.  This makes the get/set round trip observable.
- The integration test container is synchronized with healthchecks and `depends_on: condition: service_healthy` instead of a fixed `sleep`.


## [2.10.12] -- 2026-06-05

### Changed

- Modified GHA workflow to allow keeping of test-build images


## [2.10.11] -- 2026-01-23

### Changed

- Updated Scarab to v3.14.1


## [2.10.10] -- 2026-01-21

### Changed

- Updated Scarab to v3.14.0 and made downstream changes
- Updated the base Docker image to 3.14.2-slim-trixie


## [2.10.9] - 2025-12-02

### Fixed

- dl-agent was stuck in dry-run mode due to a change in configuration; this is fixed by changing the logic to set the agent in dry-run mode
- A long-standing memory leak in which messages were being kept by the receiver instead of being erased once processed is fixed


## [2.10.8] - 2025-11-04

### Changed

- Updated Scarab to v3.13.4


## [2.10.7] - 2025-10-16

### Changed

- Use rasmus-saks/release-a-changelog-action to create a GitHub release that incorporates the latest changelog information
- Updated Scarab to v3.13.2
- Updated minimum CMake version in the SimpleAmqpClient integration (external/CMakeLists.txt)


## [2.10.6] - 2025-07-10

### Fixed

- Switched integer types for message op and request type back to unsigned ints for compatibility with dl-cpp v2.10.3 and earlier
