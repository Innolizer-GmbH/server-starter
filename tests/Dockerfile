# Wegwerf-"Server" für tests/run.sh: Ubuntu mit systemd und sshd, root mit
# Test-Schlüssel, so wie ihn ein Cloud-Anbieter übergibt.
ARG UBUNTU_VERSION=24.04
FROM ubuntu:${UBUNTU_VERSION}
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      systemd systemd-sysv openssh-server sudo python3 iproute2 iptables ca-certificates curl \
 && rm -f /etc/ssh/sshd_config.d/* \
 && systemctl enable ssh \
 && mkdir -p /root/.ssh
COPY key.pub /root/.ssh/authorized_keys
RUN chmod 600 /root/.ssh/authorized_keys
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
