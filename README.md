# PKGBUILDs
ぼっちちゃんのPKGBUILD

The pacman repository `[hitori-chan]`, built from these PKGBUILDs on `main`: one release per architecture.

## Install

Add it above the other repositories in `/etc/pacman.conf`:

```ini
[hitori-chan]
SigLevel = Optional TrustAll
Server = https://github.com/hitori-chan/PKGBUILDs/releases/download/$arch
```

Its packages replace the distribution's of the same name, and `pacman -Syu` keeps them current. They are not signed.

### aarch64: the MacBook Pro 14" M3 Max (`j514map`)

On Arch Linux Ports with asahi-alarm's Apple packages: the forks' `linux-asahi`, `mesa` and `m1n1`, the audio stack, `mangohud`, `asahi-va-driver` and Hyprland's fork. Install and reboot:

```sh
# pacman -Syu linux-asahi mesa vulkan-asahi m1n1
```

### x86_64

Hyprland's fork with its `aquamarine`, and IDA's Python modules for [ida-nexus](https://github.com/HexRaysSA/ida-nexus):

```sh
# pacman -Syu hyprland-hitori python-ida-nexus
```

## Build

```sh
$ ./repo.sh build aquamarine hyprland-hitori
$ ./repo.sh check
# pacman -Syu --config pkg/pacman.conf
```

- `build` runs makepkg in a clean Arch root of its own (`pkg/root`), without root rights: it installs nothing on the machine and links the newest libraries, so a package that holds an upgrade back is rebuilt before the upgrade. It needs `base-devel` and subordinate IDs in `/etc/subuid` and `/etc/subgid` (`useradd` gives them).
- `check` resolves every built package against Arch's current ones and names what a moved soname broke.
- `pkg/pacman.conf` is the machine's own with the local repository on top.
- `./repo.sh publish ARCH` puts `pkg/ARCH` up as the release `ARCH`, each package once it is its PKGBUILD's version on `origin/main`.
