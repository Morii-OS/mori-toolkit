#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Mori OS
# SPDX-License-Identifier: BSD-3-Clause
"""The toolkit's corner-radius scale, checked instead of trusted.

The scale in ui/theme.h is the whole rule for how round a corner is: a surface takes
the radius of its kind, never a number of its own. A rule nobody can break is a
suggestion, so this script fails the build when one is broken. It

  1. reads the defaults out of src/ui/theme.h and compares them with the table below,
     which is what the header's own comment claims - retuning a token, or editing one
     line of that comment, without editing both fails here;
  2. checks the scale is still a scale (increasing, nothing lost);
  3. walks src/ for a corner radius written as a number - either defined as one
     (`kRadius = 6`) or handed straight to a paint call (`drawShadow(rect, 12, ...)`)
     - which is drift by definition;
  4. checks each token is actually read somewhere, or is listed below with the reason
     it is not.

Exceptions are recorded, not silent. NON_CORNER names the radii that are not corners
(a shadow's spread, a blur, the anatomy of an arrow), ALLOWED names the corners a file
genuinely has to own, and both are checked to still match: an exception that no longer
applies is itself a failure, so the lists shrink as the code is cleaned up instead of
lying about it.

Runs with no Qt, no display and no build tree, so it is a test rather than a paragraph
in a README. The same rules hold for the compositor and for Mori Settings, each in its
own repository's copy of this script, because a token only has to be written once but
has to be respected everywhere.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
THEME = ROOT / "src" / "ui" / "theme.h"
SRC = ROOT / "src"

# What the scale is. Changing a number here is a design decision; the header comment
# has to be changed with it, and check_documentation makes sure it was.
SCALE = {
    "smallRadius": 8,
    "mediumRadius": 10,
    "bigRadius": 12,
    "hugeRadius": 14,
    "windowRadius": 14,
    "panelRadius": 16,
}

# The tokens this tree does not read, each with the reason. A step that is unused
# without being explained is a scale that was cut in half quietly.
NOT_USED_HERE = {
    # The scale keeps its place between bigRadius and a window's corner; nothing wants
    # 14 on a control today.
    "hugeRadius": "a documented spare step of the scale",
    # No toolkit widget is a free-standing panel. Mori's shell reads the token for the
    # Control Center, the OSD, the capture toolbar and the clipboard picker.
    "panelRadius": "the shell's floating panels read it; no toolkit widget is one",
    # The toolkit draws no card of its own. Mori Settings' cards, list rows, image
    # selections and language pickers all take this step.
    "bigRadius": "Mori Settings' cards and list rows read it",
}

# Radii that are not corners: a spread, a blur, an arrow's tip. None of them is a
# surface's corner a person could hold next to another surface's.
NON_CORNER = re.compile(r"(?i)(shadow|blur|occlusion|arrow|tip|base|magnet|spread|max|sigma|raster|handle)")

# A radius a file still owns as a number: (path, name, value). Each entry is checked to
# still exist, so this list only ever gets shorter.
ALLOWED: set[tuple[str, str, float]] = set()

# A number a paint call is still allowed to be handed: (path, call, term) -> why. These
# are shapes the scale has no step for rather than surfaces with a corner. An entry that
# stops matching fails the run, so the list shrinks as the code is tidied.
EXEMPT: dict[tuple[str, str, str], str] = {
    ("ui/slider.cpp", "drawRoundedRect", "0.5"):
        "a tick mark 1 px wide and 3 px tall: half its own width, not a surface's corner",
}

# Which argument of a paint call is the radius. An argument that is exactly a number is
# drift; an expression (bounds.height / 2) or a name (theme.smallRadius) is not.
RADIUS_ARG = {
    "drawRoundedRect": 1,
    "drawSmoothRectangle": 1,
    "fillRoundedRect": 1,
    "drawShadow": 1,
    "drawOuterShadow": 1,
    "paintPlate": 2,
    "setCornerRadius": 0,
    "setBottomCornerRadius": 0,
    "setChildClipRadius": 0,
    "setBackgroundBlur": 1,
    "pushRoundedClip": 0,
}

ASSIGN = re.compile(r"\b([A-Za-z_][A-Za-z_0-9]*[Rr]adius)\s*=\s*(?!0\b|0\.0)(-?[0-9]+(?:\.[0-9]+)?)")
NUMERIC = re.compile(r"^-?[0-9]+(?:\.[0-9]+)?$")


def read(path: Path) -> list[str]:
    return path.read_text(encoding="utf-8", errors="replace").splitlines()


def find_theme_defaults() -> dict[str, float]:
    found: dict[str, float] = {}
    for line in read(THEME):
        match = re.match(r"\s*double\s+([A-Za-z_][A-Za-z_0-9]*)\s*=\s*([0-9]+(?:\.[0-9]+)?)\s*;", line)
        if match and match.group(1) in SCALE:
            found[match.group(1)] = float(match.group(2))
    return found


def check_scale(errors: list[str]) -> None:
    found = find_theme_defaults()
    for name, want in SCALE.items():
        got = found.get(name)
        if got is None:
            errors.append(f"{THEME.relative_to(ROOT)}: {name} has no default; the scale lost a step")
        elif got != want:
            errors.append(f"{THEME.relative_to(ROOT)}: {name} is {got:g}, the scale says {want:g}")
    steps = ["smallRadius", "mediumRadius", "bigRadius", "panelRadius"]
    for before, after in zip(steps, steps[1:]):
        if found.get(before) is not None and not found[before] < found[after]:
            errors.append(f"not a scale: {before} {found[before]:g} is below {after} {found[after]:g}")
    if found.get("windowRadius", 0) > found.get("panelRadius", 0):
        errors.append("a window is rounder than a panel: windowRadius exceeds panelRadius")


def check_documentation(errors: list[str]) -> None:
    """The header maps every token to the surfaces that take it. A token missing from
    that map is a token no one is meant to use, and a number in the map that no longer
    matches the default is a comment that has rotted."""
    body = "\n".join(read(THEME))
    for name, want in SCALE.items():
        listed = re.search(rf"^\s*//\s+{name}\s+([0-9]+)\b.*$", body, re.M)
        if not listed:
            errors.append(f"{THEME.relative_to(ROOT)}: the comment does not map {name} to the surfaces "
                          f"that take it")
        elif float(listed.group(1)) != want:
            errors.append(f"{THEME.relative_to(ROOT)}: the comment maps {name} to {listed.group(1)} while "
                          f"the default is {want:g}")


def used_tokens() -> set[str]:
    """Token names a file other than the header itself mentions."""
    used: set[str] = set()
    for path in SRC.rglob("*"):
        if path.suffix not in {".cpp", ".h"} or path == THEME:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for name in SCALE:
            if re.search(rf"\b{name}\b", text):
                used.add(name)
    return used


def check_uses(errors: list[str]) -> None:
    used = used_tokens()
    for name in SCALE:
        if name in NOT_USED_HERE:
            continue
        if name not in used:
            errors.append(f"token {name} is defined and read nowhere in src/ outside the header")
    for name in sorted(used & set(NOT_USED_HERE)):
        errors.append(f"{name} is explained as unread and read anyway; drop the explanation")


def arguments(text: str, start: int) -> tuple[list[str], int] | None:
    """The top-level arguments of the call whose '(' is at `start`."""
    depth = 0
    current = []
    args: list[str] = []
    for index in range(start, len(text)):
        char = text[index]
        if char in "([{":
            depth += 1
            if depth > 1:
                current.append(char)
        elif char in ")]}":
            depth -= 1
            if depth == 0:
                args.append("".join(current).strip())
                return args, index
            current.append(char)
        elif char == "," and depth == 1:
            args.append("".join(current).strip())
            current = []
        else:
            current.append(char)
    return None


def radius_term(argument: str) -> str:
    """The part of a radius argument that says the radius. A RoundedShape is
    {radius, inset, corners}, so it is the first element of the braces."""
    body = argument.strip()
    if body.startswith("{") and body.endswith("}"):
        body = body[1:-1]
        depth = 0
        for index, char in enumerate(body):
            if char in "([{":
                depth += 1
            elif char in ")]}":
                depth -= 1
            elif char == "," and depth == 0:
                return body[:index].strip()
    return body


def join_source(path: Path) -> list[tuple[int, str]]:
    """Source lines with a call's continuation lines folded in, so a paint call written
    over three lines is read as one. Each entry keeps the line number of its first."""
    lines = read(path)
    folded: list[tuple[int, str]] = []
    number = 1
    while number <= len(lines):
        text = lines[number - 1]
        open_count = text.count("(") - text.count(")")
        span = [text]
        while open_count > 0 and number + len(span) <= len(lines):
            extra = lines[number - 1 + len(span)]
            span.append(extra)
            open_count += extra.count("(") - extra.count(")")
        folded.append((number, " ".join(part.strip() for part in span)))
        number += len(span)
    return folded


def check_literals(errors: list[str]) -> None:
    matched: set[tuple[str, str, float]] = set()
    matched_exempt: set[tuple[str, str, str]] = set()
    for path in sorted(SRC.rglob("*")):
        if path.suffix not in {".cpp", ".h"}:
            continue
        rel = str(path.relative_to(SRC))
        for number, line in enumerate(read(path), 1):
            if line.strip().startswith(("//", "*", "/*")):
                continue
            for match in ASSIGN.finditer(line):
                name, value = match.group(1), float(match.group(2))
                if NON_CORNER.search(name) or rel == "ui/theme.h":
                    continue
                if (rel, name, value) in ALLOWED:
                    matched.add((rel, name, value))
                    continue
                errors.append(f"src/{rel}:{number}: {name} = {value:g} is a corner radius written as a "
                              f"number; take it from Theme, or record the exception and say why")
        for number, folded in join_source(path):
            if folded.strip().startswith(("//", "*", "/*")):
                continue
            for call, index in RADIUS_ARG.items():
                for match in re.finditer(rf"\b{call}\(", folded):
                    args = arguments(folded, match.end() - 1)
                    if not args:
                        continue
                    if len(args[0]) <= index:
                        errors.append(f"src/{rel}:{number}: {call}() does not show a radius argument; "
                                      f"check-design-tokens.py needs to know which one it is")
                        continue
                    term = radius_term(args[0][index])
                    if not NUMERIC.match(term) or term in {"0", "0.0", "-0"}:
                        continue
                    if (rel, call, term) in EXEMPT:
                        matched_exempt.add((rel, call, term))
                        continue
                    errors.append(f"src/{rel}:{number}: {call}() is handed {term} for its radius; "
                                  f"a surface takes a step of the Theme scale")
    for entry in sorted(ALLOWED - matched):
        errors.append(f"src/{entry[0]}: the recorded exception {entry[1]} = {entry[2]:g} matches nothing "
                      f"any more; drop it from this script")
    for entry in sorted(set(EXEMPT) - matched_exempt):
        errors.append(f"src/{entry[0]}: the recorded exemption {entry[1]}(..., {entry[2]}) matches nothing "
                      f"any more: {EXEMPT[entry]}")


def main() -> int:
    if not THEME.exists():
        print(f"check-design-tokens: {THEME} is not there", file=sys.stderr)
        return 2
    errors: list[str] = []
    check_scale(errors)
    check_documentation(errors)
    check_uses(errors)
    check_literals(errors)

    found = find_theme_defaults()
    print("corner radius scale:")
    for name, want in SCALE.items():
        print(f"  {name:<13} {found.get(name, float('nan')):>5g} px   {NOT_USED_HERE.get(name, '')}")
    if errors:
        print()
        for error in errors:
            print(f"FAIL {error}")
        return 1
    print("ok: the scale, its documentation and its uses agree")
    return 0


if __name__ == "__main__":
    sys.exit(main())
