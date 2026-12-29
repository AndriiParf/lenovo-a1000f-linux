FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc-arm-linux-gnueabihf \
    binutils-arm-linux-gnueabihf \
    build-essential \
    bc \
    bison \
    flex \
    libssl-dev \
    libelf-dev \
    libncurses-dev \
    device-tree-compiler \
    cpio \
    xz-utils \
    lz4 \
    gzip \
    python3 \
    kmod \
    e2fsprogs \
    git \
    curl \
    ca-certificates \
    file \
    && dpkg --add-architecture armhf \
    && apt-get update \
    && mkdir -p /opt/armhf-busybox /tmp/bb \
    && cd /tmp/bb \
    && apt-get download busybox-static:armhf \
    && dpkg-deb -x busybox-static_*.deb /opt/armhf-busybox \
    && rm -rf /tmp/bb /var/lib/apt/lists/*
