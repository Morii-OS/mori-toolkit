#!/usr/bin/env python3
"""Checks the Mori Bloom set in data/brand against what it claims to be.

Stdlib only, on purpose: this is the identity gate that has to run on a packaging host
and in a CI container that has neither numpy nor scikit-image, where the generator
cannot run at all. It therefore checks the things that can be checked from the files -
that the reference is the one everything says it is, that the set is complete, that
each master is inked the way its name promises, and that the build installs every file
a consumer will ask for - and it never tries to re-measure the mark. Run
`scripts/generate-identity.py data/brand/source/mori-bloom-reference.png /tmp/out` and
diff for that; tests/branding_test.cpp is the C++ half.

Usage, from the repository root:  python3 scripts/check-identity.py [--brand DIR]
"""

import hashlib
import json
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# The eleven files the resolver hands out, and the installed set's whole content.
MASTERS = (
    "mori-bloom.svg", "mori-bloom-dark.svg", "mori-bloom-light.svg",
    "mori-bloom-symbolic.svg", "mori-bloom-symbolic-dark.svg", "mori-bloom-symbolic-light.svg",
    "mori-bloom-micro.svg", "mori-bloom-micro-dark.svg", "mori-bloom-micro-light.svg",
    "geometry.json", "tone.json",
)

# Every master is named for the ground it is drawn on: -dark is light ink for a dark
# field. A file whose name and ink disagree is the drift this whole directory exists to
# stop, because the callers pass a boolean and never a colour.
INK = {"-dark": "#FFFFFF", "-light": "#000000"}

# The keys the consumers read. render.py in mori-boot-theme draws GRUB's mark out of
# these numbers, and its ci-brand.sh asks for the same list; a key dropped here silently
# changes a boot menu rather than a header.
GEOMETRY_KEYS = ("canvas", "petalW", "petalH", "gutterX", "gutterY", "sideRadius",
                 "innerRadius", "markW", "markH")

problems = []


def fail(message):
    problems.append(message)


def sha256(path):
    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def png_size(path):
    with open(path, "rb") as handle:
        header = handle.read(24)
    if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        return None
    return struct.unpack(">II", header[16:24])


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def check_reference(brand):
    """The committed sheet, the record written from it and the prose all agree."""
    path = os.path.join(brand, "source", "mori-bloom-reference.png")
    if not os.path.isfile(path):
        fail("data/brand/source/mori-bloom-reference.png is missing: without the sheet "
             "the masters cannot be audited or regenerated, only admired")
        return None
    digest = sha256(path)
    geometry = json.loads(read(os.path.join(brand, "geometry.json")))
    record = geometry.get("reference")
    if record is None:
        fail("geometry.json records no reference, so nothing says which sheet the numbers "
             "were measured from - regenerate the set from the committed one")
    else:
        if record.get("sha256") != digest:
            fail(f"geometry.json was written from another sheet: it records "
                 f"{record.get('sha256')}, the file here is {digest}")
        size = png_size(path)
        if size is None:
            fail(f"{path}: not a readable PNG")
        elif (record.get("width"), record.get("height")) != size:
            fail(f"geometry.json says the reference is {record.get('width')}x"
                 f"{record.get('height')}, the file is {size[0]}x{size[1]}")
    provenance = os.path.join(brand, "PROVENANCE.md")
    if not os.path.isfile(provenance):
        fail("data/brand/PROVENANCE.md is missing: nothing in this directory says where "
             "the mark came from or who may change it")
    elif digest not in read(provenance):
        fail(f"PROVENANCE.md does not name {digest}, the hash of the sheet it describes")
    return digest


def check_masters(brand):
    for name in MASTERS:
        path = os.path.join(brand, name)
        if not os.path.isfile(path):
            fail(f"{name} is missing: a consumer that asks for it draws nothing")
        elif os.path.getsize(path) == 0:
            fail(f"{name} is empty")
    for name in MASTERS:
        path = os.path.join(brand, name)
        if not name.endswith(".svg") or not os.path.isfile(path):
            continue
        body = read(path)
        ground = "-dark" if name.endswith("-dark.svg") else (
                "-light" if name.endswith("-light.svg") else "")
        if not ground:
            # The unprefixed master inherits: it is the file a desktop entry or an icon
            # theme includes rather than references, where the surrounding colour is the
            # caller's to give.
            if 'fill="currentColor"' not in body:
                fail(f"{name}: neither -dark nor -light, so it must draw with currentColor "
                     "rather than pick a colour for its callers")
            continue
        want = INK[ground]
        if f'fill="{want}"' not in body:
            fail(f"{name}: no fill=\"{want}\", though its name promises the ink for a "
                 + ("dark" if ground == "-dark" else "light") + " ground")


def check_installed():
    """Every file a resolver can hand out has to be in the package."""
    body = read(os.path.join(ROOT, "src", "CMakeLists.txt"))
    # The install() call that names data/brand, not the first install() call: there are
    # several, and a block that does not mention this directory proves nothing.
    blocks = [m.group(1) for m in re.finditer(r"install\(FILES(.*?)DESTINATION", body, re.S)
              if "data/brand" in m.group(1)]
    if not blocks:
        fail("src/CMakeLists.txt installs no data/brand, so markFile() finds nothing on "
             "an installed system however correct this directory is")
        return
    listed = set(re.findall(r"data/brand/([\w.-]+)", "\n".join(blocks)))
    missing = [name for name in MASTERS if name not in listed]
    if missing:
        fail("installed by CMake from this directory, but not: " + ", ".join(missing)
             + " - a surface that asks for one gets the empty string and draws no mark")
    extra = sorted(listed.difference(MASTERS))
    if extra:
        fail("installed but unknown to the identity set: " + ", ".join(extra))


def check_geometry(brand):
    geometry = json.loads(read(os.path.join(brand, "geometry.json")))
    missing = [key for key in GEOMETRY_KEYS if key not in geometry]
    if missing:
        fail("geometry.json has no " + ", ".join(missing))
    tone = json.loads(read(os.path.join(brand, "tone.json")))
    # Two bands by two grounds: the tone master needs the measured profile for each
    # petal family on whichever panel it was taken from.
    want = {f"{band}-{ground}" for band in ("A", "B") for ground in ("dark", "light")}
    if set(tone) != want:
        fail(f"tone.json describes {sorted(tone)}, expected {sorted(want)}")


if __name__ == "__main__":
    argv = sys.argv[1:]
    brand = os.path.join(ROOT, "data", "brand")
    for i, argument in enumerate(argv):
        if argument == "--brand":
            if i + 1 >= len(argv):
                print("--brand wants a directory", file=sys.stderr)
                sys.exit(2)
            brand = argv[i + 1]
        elif argument.startswith("--brand="):
            brand = argument.split("=", 1)[1]
    if not os.path.isdir(brand):
        print(f"{brand}: no such directory", file=sys.stderr)
        sys.exit(2)
    if not os.path.isfile(os.path.join(brand, "geometry.json")):
        print(f"{brand}: no geometry.json, so this is not a brand directory", file=sys.stderr)
        sys.exit(2)

    check_reference(brand)
    check_masters(brand)
    check_geometry(brand)
    # The install list is this repository's own; a --brand pointing elsewhere has none.
    if os.path.realpath(brand) == os.path.realpath(os.path.join(ROOT, "data", "brand")):
        check_installed()

    for problem in problems:
        print(f"FAIL {problem}", file=sys.stderr)
    if problems:
        sys.exit(1)
    print(f"ok: {len(MASTERS)} files in {os.path.relpath(brand, ROOT)}, the reference is the "
          "one they record, each master is inked as its name says, and CMake installs all of them")
