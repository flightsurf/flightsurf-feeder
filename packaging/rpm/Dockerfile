# Build environment for the Fedora RPMs (x86_64, aarch64), per platform with
# docker buildx. FEDORA_RELEASE: one of FEDORA_RELEASES in packaging/pins.env.
ARG FEDORA_RELEASE=45
FROM fedora:${FEDORA_RELEASE}
RUN dnf -y install --setopt=install_weak_deps=False \
        rpm-build rpmlint systemd-rpm-macros gcc make git tar gzip \
        ncurses-devel zlib-devel libzstd-devel python3-devel python3-setuptools \
        createrepo_c rpm-sign gnupg2 \
    && dnf clean all
