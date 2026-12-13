# Test image: Ubuntu 24.04 with systemd as PID 1.
# Run privileged (systemd + Docker-in-Docker for the sudo-script step):
#   docker build -t agent-bootstrap-test:24.04 -f tests/Dockerfile .
#   docker run --privileged -d --name ab-test-<agent> agent-bootstrap-test:24.04
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      systemd systemd-sysv dbus libpam-systemd \
      ca-certificates curl git sudo \
 && rm -rf /var/lib/apt/lists/*

# Deploy user without sudo rights, mirroring the real servers.
RUN useradd -m -s /bin/bash tester \
 && mkdir -p /var/log/journal

STOPSIGNAL SIGRTMIN+3
CMD ["/lib/systemd/systemd"]
