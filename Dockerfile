# Dockerfile — builds and installs dripline-cpp.
#
# This Dockerfile starts FROM a pre-built dependencies image (Dockerfile.deps)
# that contains all build dependencies (system packages, pybind11, BDE, rmqcpp).
# Building the full image is a two-step process:
#
# Step 1 — Build (or pull) the deps image:
#
#   # Option A: pull the pre-built image from GHCR (fastest)
#   DEPS_IMAGE=ghcr.io/driplineorg/dripline-cpp:deps-latest
#
#   # Option B: build deps locally (needed when deps change or working offline)
#   docker build \
#     -f Dockerfile.deps \
#     --build-arg narg=$(nproc) \
#     -t dripline-cpp-deps:local \
#     .
#   DEPS_IMAGE=dripline-cpp-deps:local
#
# Step 2 — Build dripline-cpp:
#
#   docker build \
#     --build-arg deps_image=${DEPS_IMAGE} \
#     --build-arg build_type=Release \
#     -t dripline-cpp:local \
#     .
#
# Note: if deps_image is omitted, the ARG below defaults to the upstream Python
# base image, which lets `docker build .` work but will rebuild deps from scratch.

ARG deps_image=python:3.15-slim-trixie

FROM ${deps_image}

# note that the build dir is *not* in source, this is so that the source can be mounted onto the container without covering the build target

ARG build_type=Release
ARG build_examples=FALSE
ARG enable_testing=FALSE
ARG narg=2
ARG git_commit=""
ARG git_describe=""

COPY documentation /usr/local/src/documentation
COPY scarab /usr/local/src/scarab
COPY library /usr/local/src/library
COPY executables /usr/local/src/executables
COPY testing /usr/local/src/testing
COPY examples /usr/local/src/examples
COPY CMakeLists.txt /usr/local/src/CMakeLists.txt
COPY dripline_shield.json /usr/local/src/dripline_shield.json
COPY DriplineConfig.cmake.in /usr/local/src/DriplineConfig.cmake.in

RUN mkdir -p /usr/local/build && \
    cd /usr/local/build && \
    cmake ../src && \
    # unclear why I have to run cmake twice
    cmake -DCMAKE_BUILD_TYPE=${build_type} \
        -DCMAKE_INSTALL_PREFIX:PATH=/usr/local \
        -DDripline_BUILD_EXAMPLES:BOOL=${build_examples} \
        -DDripline_ENABLE_TESTING:BOOL=${enable_testing} \
        -DDripline_BUILD_PYTHON:BOOL=TRUE \
        -DPBUILDER_PY_INSTALL_IN_SITELIB=TRUE \
        ${git_commit:+-DDripline_GIT_COMMIT="${git_commit}"} \
        ${git_describe:+-DDripline_GIT_DESCRIBE="${git_describe}"} \
        ../src && \
    make -j${narg} install

# TODO: rm -rf /usr/local/src
