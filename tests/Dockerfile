# Debian bookworm test image: shellcheck, bats and mawk (bookworm's default
# awk), plus systemd for the integration tests.
ARG BASE=debian:bookworm
FROM ${BASE}
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bats bats-assert bats-support shellcheck mawk gnupg \
        systemd systemd-sysv dbus procps coreutils netcat-openbsd socat \
    && apt-get clean && rm -rf /var/lib/apt/lists/* \
    && test "$(readlink -f "$(command -v awk)")" = /usr/bin/mawk
# Only what the tests need from systemd.
RUN find /etc/systemd/system /lib/systemd/system -path '*.wants/*' \
        \( -name '*getty*' -o -name '*udev*' -o -name 'systemd-logind*' -o -name '*timesyncd*' \) -delete || true
STOPSIGNAL SIGRTMIN+3
CMD ["/lib/systemd/systemd"]
