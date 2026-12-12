# zirconium-base

A personal [bootc](https://bootc-dev.github.io/bootc/) image layered on
[zirconium](https://github.com/zirconium-dev/zirconium), an opinionated Niri
desktop image. Built and pushed to GHCR by `.github/workflows/build-os.yml` on
every push to `main` and weekly on Sunday.

## Decisions

Notes on why the `Containerfile` looks the way it does, so the reasoning does
not have to be rediscovered.

### Nothing the base already ships

`git`, `distrobox`, `tree`, `wl-clipboard` and `jq` were dropped after checking
them against the base image's RPM database. Verify before adding anything:

```
podman run --rm ghcr.io/zirconium-dev/zirconium:latest rpm -qa --qf '%{NAME}\n' | sort -u
```

Dropping `git` means `git-core` from the base provides `/usr/bin/git`, but there
are no man pages and no `git-svn` / `git-send-email` / `git-subtree`. Add the
`git` metapackage back if those are wanted; it pulls in `git-core-doc` (~19 MiB)
and some perl.

`qemu-kvm` and `libvirt` resolve to 0 bytes themselves — they are metapackages —
but they pull the real payload that `virt-manager` needs, so they stay.

### Put back what zirconium excludes or never pulls in

Zirconium installs `@standard` but its build-time `dnf.conf` excludes, among
others, `traceroute`, `tcpdump`, `mtr` and `plocate`. The first three are
re-added here as basic network diagnostics; `plocate` is left out. `strace`
and `perf` complete the tracing set next to bpftrace/bcc-tools/trace-cmd.
`make` is added because the base ships `gcc`/`binutils` (for brew) but not
`make`, and `git-lfs` because the base only has `git-core`.

### `systemctl enable sshd` is deliberate

The base ships `/usr/lib/systemd/system-preset/01-zirconium.preset` containing
`disable sshd.service` and `disable sshd.socket`, overriding Fedora's default
preset. The `enable` line in the `Containerfile` overrides that back. It is not
redundant; do not remove it.

### Docker: skipped, podman only

Podman's socket speaks the Docker API, which covers most tooling. Docker was
considered and skipped because a second daemon writing iptables rules alongside
netavark and zirconium's firewalld is a recurring source of container
networking bugs, and the `docker` group is root-equivalent — it gives away the
main benefit of the rootless setup.

Revisit if one of these actually bites:

- Dockerfiles pinning a BuildKit frontend (`# syntax=docker/dockerfile:1.x`);
  buildah cannot use custom frontends. `RUN --mount=type=cache|secret` and
  heredocs do work.
- `docker buildx build --platform a,b --push` in one command. Podman needs
  `podman build --platform` twice plus `podman manifest`.
- Something that must be running before login. Rootless podman containers live
  in the systemd user session; `loginctl enable-linger` or quadlets solve it.
- Testcontainers / devcontainers friction (Ryuk needs
  `TESTCONTAINERS_RYUK_PRIVILEGED=true`).
- `docker compose watch` and other compose v2 features `podman-compose` lacks.

The cheap middle path before real `docker-ce`: Fedora's own `docker-cli` and
`docker-compose` pointed at the podman socket, or `podman-docker` for a
`/usr/bin/docker` shim. Install `podman-docker` **or** `docker-cli`, never both
— they both own `/usr/bin/docker`.

### `podman.socket` is enabled per user, not system-wide

`systemctl --global enable podman.socket` turns on the **user** socket for every
account, at `$XDG_RUNTIME_DIR/podman/podman.sock`. That is the Docker-compatible
API testcontainers, Act and devcontainers expect, and it stays rootless. The
system socket (`/run/podman/podman.sock`) is left off: using it needs root, the
same root-equivalence problem as the `docker` group above.

Tools still look for `/var/run/docker.sock` by default, so point them at it:

```
export DOCKER_HOST=unix://$XDG_RUNTIME_DIR/podman/podman.sock
```

### bluefin-dx comparison

Checked against [bluefin](https://github.com/ublue-os/bluefin)'s
`build_files/dx/00-dx.sh` and `system_files/dx/`.

Adopted, with three deviations from bluefin's list:

- Cross-arch builds use `qemu-user-static-aarch64` and `qemu-user-static-arm`
  rather than the `qemu-user-static` metapackage, which drags in all 18
  architectures — 27 MiB against ~165 MiB for the same capability. **Not**
  `qemu-user-binfmt`: it registers the *dynamic* interpreters
  (`/usr/lib/binfmt.d/qemu-aarch64-dynamic.conf`), which cannot resolve their
  libraries inside a foreign-arch container rootfs. The static per-arch packages
  ship their own `-static.conf` and self-register, so nothing else is needed for
  `podman build --platform linux/arm64` to work.
- `bcc-tools` rather than `bcc` — the tools under `/usr/share/bcc/tools` are the
  point; the `bcc` library comes along as a dependency.
- No `p7zip` / `p7zip-plugins` — the base already ships `7zip`, which dnf
  resolves those names onto.

### libvirt's `/var` directories

The libvirt and swtpm RPMs ship `/var/lib/libvirt/*`, `/var/log/libvirt`,
`/var/cache/libvirt` and `/var/lib/swtpm-localca` as packaged directories, but
bootc seeds `/var` from the image only at install time. A machine that
`bootc switch`es to this image never gets them.

`files/usr/lib/tmpfiles.d/zirconium-base-libvirt.conf` recreates them with the
owners and modes from libvirt's own spec file (daemon-common, network, secret
and qemu driver), plus `/var/lib/swtpm-localca`, without which TPM-enabled VMs
fail to start ([bluefin#4916](https://github.com/ublue-os/bluefin/issues/4916)).
`libvirt-relabel.service` runs `restorecon -R` over those trees on boot,
before the libvirt daemons, for anything that predates the rules.

This follows bluefin's `libvirt-workaround.service` and
`libvirt-workaround.conf`, but bluefin's tmpfiles entry only covers
`/var/log/libvirt`; here the full set is listed so `virtqemud` never has to
create its state directories with the wrong owner. lxc and libxl directories
are left to their daemons.

Deliberately not wanted: cockpit (7 packages, web admin UI), `incus`/`lxc`,
`rocm-*` (AMD compute), VS Code from the Microsoft repo, `virt-v2v`, `tiptop`,
`nicstat`, `osbuild-selinux`, `podman-machine` (podman in a VM — pointless on
native Linux).

### Android

`android-tools` provides `adb`, `fastboot` and bootimg/sparse-image utilities.
It is not an SDK — no `sdkmanager`, build-tools, Gradle or emulator. Those live
in `$HOME`, via Android Studio (Flatpak `com.google.AndroidStudio`, which
bundles a JDK and manages the SDK) or via `mise` for the JDK plus a manual
`cmdline-tools`.

Two things to know:

- **USB device access is handled by systemd, not by extra rules.** Since
  systemd 258 (backported to Fedora 42's 257.5-6), the stock
  `70-uaccess.rules` tags any USB interface with the adb or fastboot class
  triplet (`ff/42/01`, `ff/42/03`, `dc/02/01`) as `ID_DEBUG_APPLIANCE=android`
  and grants it `uaccess`. That matches by protocol, not by vendor ID, so
  every phone in adb or fastboot mode works without a hardware list and
  without a `plugdev` group. The `Containerfile` greps for the rule so a base
  that drops it fails the build. Two limits: `uaccess` grants the ACL to the
  user of the *active local seat session*, so `adb` over SSH works only while
  that same user is logged in at the console; and vendor
  flashing modes that are not adb/fastboot (Samsung Odin/Heimdall, Qualcomm
  EDL, MediaTek BROM) are not covered. Those would need vendor-ID rules in
  `/usr/lib/udev/rules.d/`, since `/usr` is immutable. Check a device with
  `udevadm info /dev/bus/usb/BBB/DDD | grep DEBUG_APPLIANCE` and
  `getfacl /dev/bus/usb/BBB/DDD`.
- **Android Studio's platform-tools ships its own `adb`.** Two versions fight
  over port 5037 (`adb server version doesn't match`). Keep `PATH` consistently
  preferring one.

The emulator needs no extra setup: the base's `50-udev-default.rules` already
sets `/dev/kvm` to mode 0666, so no `kvm` group membership is required.

### Zirconium enables firewalld

Relevant when debugging container or VM networking — firewalld is on by default
via the base's preset.
