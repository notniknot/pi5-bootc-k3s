FROM quay.io/almalinuxorg/almalinux-bootc-rpi:10.3-20261224@sha256:0eedbd7674fd9dfffe7ec47dc1a8a9042f4fa121341615db28e524a50381d343

# renovate: datasource=github-releases depName=k3s-io/k3s
ARG K3S_VERSION=v1.37.4+k3s1
# renovate: datasource=github-releases depName=k3s-io/k3s-selinux
ARG K3S_SELINUX_VERSION=v1.6.stable.1

RUN dnf install -y NetworkManager-wifi wpa_supplicant wireless-regdb && dnf clean all

# The checksums catch damaged downloads, not a compromised release.
# The SELinux policy has no stable EL10 build yet, so this uses the EL9 one.
RUN set -euo pipefail; \
    cd "$(mktemp -d)"; \
    base="https://github.com/k3s-io/k3s/releases/download/${K3S_VERSION/+/%2B}"; \
    curl -fsSL --retry 3 -O "$base/k3s-arm64" -O "$base/sha256sum-arm64.txt"; \
    grep ' k3s-arm64$' sha256sum-arm64.txt | sha256sum -c -; \
    install -m 0755 k3s-arm64 /usr/bin/k3s; \
    ln -s k3s /usr/bin/kubectl; \
    v="${K3S_SELINUX_VERSION#v}"; \
    rpm="k3s-selinux-${v/.stable./-}.el9.noarch.rpm"; \
    base="https://github.com/k3s-io/k3s-selinux/releases/download/${K3S_SELINUX_VERSION}"; \
    curl -fsSL --retry 3 -O "$base/$rpm" -O "$base/sha256sum-centos9-noarch.txt"; \
    grep "$rpm" sha256sum-centos9-noarch.txt | awk -v f="$rpm" '{print $1 "  " f}' | sha256sum -c -; \
    dnf install -y "./$rpm"; \
    dnf clean all; \
    rm -rf "$PWD"

# Bug in rpi-bootc-bootloader v0.0.8: updates fail to install if kernel
# arguments follow ostree=, which is where bootc puts ours.
RUN sed -i 's#ostree=\\(\[^ \]\*\\)/#ostree=\\([^ ]*\\).*/#' /usr/bin/rpi-bootc-bootloader

COPY rootfs/ /

# Updates are started by hand, not by the base image's timer.
RUN systemctl disable bootc-fetch-apply-updates.timer \
    && systemctl mask bootc-fetch-apply-updates.timer \
    && systemctl enable trial-boot-check.service \
    && rm -rf /var/cache/* /var/log/* /var/lib/dnf /tmp/* \
    && bootc container lint
