ARG img_user=ghcr.io/driplineorg
ARG img_repo=dripline-cpp
ARG img_tag=latest-dev

FROM ${img_user}/${img_repo}:${img_tag}

RUN apt-get update && \
    apt-get --fix-missing  -y install \
        npm \
        curl \
        jq \
        bats && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* && \
    npm install -g newman
