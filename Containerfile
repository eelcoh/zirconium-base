FROM ghcr.io/zirconium-dev/zirconium:latest

# Install additional tools, then clean the dnf cache
# to not make the image larger than necessary
RUN curl -fsSL https://mise.jdx.dev/rpm/mise.repo -o /etc/yum.repos.d/mise.repo && \
    dnf -y install zsh atuin zoxide \
    virt-manager qemu-kvm libvirt \
    virt-viewer qemu-img qemu-char-spice qemu-device-usb-redirect \
    podman-compose podman-tui \
    qemu-user-static-aarch64 qemu-user-static-arm \
    sysprof traceroute htop iotop numactl \
    bpftrace bpftop bcc-tools trace-cmd \
    flatpak-builder genisoimage udica ydotool \
    ptyxis mise httpie gh \
    android-tools && \
    dnf clean all

# libvirt's /var directories for machines that `bootc switch` to this image
# (see README, "libvirt's /var directories")
COPY files/ /

# make sure required services are enabled
RUN systemctl enable sshd
RUN systemctl enable libvirtd
RUN systemctl enable libvirt-relabel.service

# final image check
RUN bootc container lint
