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

`aquamarine` with its patches, and IDA's Python modules for [ida-nexus](https://github.com/HexRaysSA/ida-nexus):

```sh
# pacman -Syu python-ida-nexus
```

## Build

`./repo.sh build PKGBASE...` makes packages into `pkg/<arch>` with makepkg (the build dependencies installed, no Arch update pending); `./repo.sh publish ARCH` puts `pkg/ARCH` up as the release `ARCH`, each package once it is its PKGBUILD's version on `origin/main`.
