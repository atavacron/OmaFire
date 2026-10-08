FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        bc \
        bison \
        build-essential \
        ca-certificates \
        device-tree-compiler \
        flex \
        gcc-aarch64-linux-gnu \
        git \
        libelf-dev \
        libssl-dev \
        python3 \
        rsync \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
