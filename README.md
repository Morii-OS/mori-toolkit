# Mori Toolkit

The UI toolkit of the Mori desktop: a C++20 Wayland client library that draws with Skia on GLES, with retained views, text layout, controls and frame-paced animation. The compositor, every built-in application and the platform theme are built on it, which makes it the repository with the most consequences.

## Dependencies

### Debian/Ubuntu

```shell
sudo apt install cmake ninja-build clang pkg-config python3 git \
    libwayland-dev wayland-protocols libegl-dev libgles-dev libxkbcommon-dev libsystemd-dev \
    libfontconfig-dev libfreetype-dev libharfbuzz-dev libicu-dev \
    libpng-dev libjpeg-dev zlib1g-dev libexpat1-dev \
    libwebp-dev libtiff-dev libheif-dev libjxl-dev
```

### Arch Linux

```shell
sudo pacman -S --needed base-devel cmake ninja clang pkgconf python git \
    wayland wayland-protocols libglvnd libxkbcommon systemd-libs fontconfig freetype2 harfbuzz icu \
    libpng libjpeg-turbo zlib expat libwebp libtiff libheif libjxl
```

## Build

Skia is fetched at a pinned revision and built as part of the project:

```shell
scripts/fetch-skia.sh
mkdir build
cd build
cmake ..
make
```

`examples/` has a demo window, `cutefish-toolkit-demo`, and
`cutefish-toolkit-gallery` with every control.

## License

BSD-3-Clause; see [LICENSE](LICENSE).

## Part of Mori OS

Mori OS is a personal Linux distribution for people at home on a Mac. Its desktop
is derived from the [Cutefish](https://github.com/cutefishos) desktop, and this
repository is Mori's copy of
[`cutefishos/cutefish-toolkit`](https://github.com/cutefishos/cutefish-toolkit).

**Naming.** The library target, the headers and the installed package names keep the upstream spelling, because every component in the desktop links against them and because `find_package(cutefish_toolkit)` is the interface.

**Provenance.** No commit was rewritten and no licence header was changed during
the migration, so `git log` and `git blame` in this repository still name the
original authors. The licence terms of each component and the record of what Mori
is built on live in
[`mori-os`](https://github.com/Morii-OS/mori-os) — see
[docs/architecture.md](https://github.com/Morii-OS/mori-os/blob/main/docs/architecture.md)
for how the pieces fit.

**Build.** This repository is compiled and tested by Mori's own continuous
integration, the reusable workflows in
[`Morii-OS/.github`](https://github.com/Morii-OS/.github), against Mori sources on
every push and pull request.

**Status.** Mori CI builds it and runs its 765 tests on every push and pull request. Mori publishes no download yet - no APT repository, no signing key of its own, no ISO to install from - so the way to use it is to build it from source.

**Contributing.** [How to send a change](https://github.com/Morii-OS/.github/blob/main/CONTRIBUTING.md) - [build guide](https://github.com/Morii-OS/mori-os/blob/main/docs/building.md) - [where to ask](https://github.com/Morii-OS/.github/blob/main/SUPPORT.md)
