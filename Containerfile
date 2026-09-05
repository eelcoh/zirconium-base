FROM ghcr.io/zirconium-dev/zirconium:latest

# Install additional tools, then clean the dnf cache
# to not make the image larger than necessary
RUN curl -fsSL https://mise.jdx.dev/rpm/mise.repo -o /etc/yum.repos.d/mise.repo && \
    dnf -y install zsh atuin zoxide \
    virt-manager qemu-kvm libvirt \
    podman-compose \
    sysprof traceroute htop \
    ptyxis mise httpie gh \
    android-tools && \
    dnf clean all

# make sure required services are enabled
RUN systemctl enable sshd
RUN systemctl enable libvirtd

# final image check
RUN bootc container lint
