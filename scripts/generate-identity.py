#!/usr/bin/env python3
"""Generates the Mori Bloom masters from the approved reference sheet.

The reference is one image carrying two panels: the mark on a black field and the
same mark on a white field. Both are measurements of the same artwork, so this script
uses each for what it measures best and never invents anything the sheet does not
show.

What it does, in order:

  1. recovers ink coverage from each panel by un-premultiplying against that panel's
     own field, which is the only way the two agree - colour-keying fails because the
     light petals reach 255 on a 254 background;
  2. takes the union of the two as the petal silhouette, and fits a rounded rectangle
     - a box plus four independent corner radii - to each petal by maximising IoU.
     The fit is what fixes the proportions; nothing is drawn to eye;
  3. averages the four fits over the reference's own 180-degree pairs, so the mark is
     exactly symmetric;
  4. measures the fold inside each petal as the ink profile across the petal's short
     axis, and carries it into the master as gradient stops that name the master's own
     ink on every stop;
  5. emits the tone master, the symbolic master for panels and menus, and the micro
     master for 16 px, each in dark-ink and light-ink form.

The gutter is the one dimension the symbolic and micro variants change. The reference
gutter is 4.1% of the mark's width, and at 22 device pixels the four petals merge
into one mass; opening the gutter changes nothing about the petal shapes and is the
only way the mark stays readable there. The scales used are the smallest measured to
keep four separate petals at that size.

Usage, from the repository root:

    python3 scripts/generate-identity.py <reference.png> data/brand

Requires numpy, scipy and scikit-image.
"""

import hashlib
import json
import os
import struct
import sys

import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.optimize import minimize

# The sheet's geometry, measured from the raster: both marks span columns 195..687,
# the dark panel's mark occupies rows 181..711 and the light panel's the same 531 rows
# at 1064..1594.
COLS = (195, 688)
ROWS = {"dark": (181, 712), "light": (1064, 1595)}

CANVAS = 1000.0
MARK_HEIGHT_UNITS = 880.0
SYMBOLIC_GUTTER = 2.4   # smallest scale measured to keep four petals apart at 22 px
MICRO_GUTTER = 3.2      # smallest scale measured to keep four petals apart at 16 px
BINS = 5

ALPHA = {}
FIT = {}

# ------------------------------------------------------------------ measurement


def ink_coverage(path):
    """Ink coverage per panel, un-premultiplying each against its own field."""
    lum = np.asarray(Image.open(path).convert("RGB"), dtype=np.float64).mean(axis=2)
    x0, x1 = COLS
    out = {}
    for name, (r0, r1) in ROWS.items():
        patch = lum[r0:r1, x0:x1]
        bg = float(np.median(lum[max(r0 - 24, 0):r0 - 6, x0:x1]))
        span = (255.0 - bg) if name == "dark" else bg
        delta = (patch - bg) if name == "dark" else (bg - patch)
        out[name] = np.clip(delta / span, 0.0, 1.0)
    return out


def petal_mask_of(alpha, threshold=0.12):
    """The four petals, as the reference's own connected components."""
    lab, n = ndimage.label(alpha > threshold)
    out = []
    for i in range(1, n + 1):
        s = lab == i
        if s.sum() < 3000:
            continue
        ys, xs = np.where(s)
        out.append((int(xs.min()), int(ys.min()), int(xs.max() - xs.min() + 1),
                    int(ys.max() - ys.min() + 1), s))
    out.sort(key=lambda t: (t[1] // 200, t[0]))
    return out


def raster(shape, box, radii):
    """A rounded rectangle with independent corner radii, as a bitmap."""
    h, w = shape
    x, y, bw, bh = [int(round(v)) for v in box]
    rr, cc = np.mgrid[0:h, 0:w]
    inside = (cc >= x) & (cc < x + bw) & (rr >= y) & (rr < y + bh)
    keep = np.ones(inside.shape, dtype=bool)
    corners = (((x, y), radii[0], (-1, -1)), ((x + bw, y), radii[1], (1, -1)),
               ((x + bw, y + bh), radii[2], (1, 1)), ((x, y + bh), radii[3], (-1, 1)))
    for (cx, cy), r, (sx, sy) in corners:
        if r <= 0:
            continue
        qx, qy = cx - sx * r, cy - sy * r
        near = ((cc - qx) * sx >= 0) & ((rr - qy) * sy >= 0)
        keep &= ~(near & (np.hypot(cc - qx, rr - qy) > r))
    return inside & keep


def fit_petal(mask, seed):
    """The rounded rectangle that best covers one measured petal."""
    h, w = mask.shape
    x, y, bw, bh = seed

    def neg_iou(v):
        box = (int(round(v[0])), int(round(v[1])), int(round(v[2])), int(round(v[3])))
        if box[2] < 20 or box[3] < 20:
            return 1.0
        m = raster((h, w), box, v[4:8])
        return -np.logical_and(m, mask).sum() / max(np.logical_or(m, mask).sum(), 1)

    rng = np.random.default_rng(7)
    seeds = [[x, y, bw, bh, 4, 60, 14, 60], [x, y, bw, bh, 10, 95, 20, 95],
             [x, y, bw, bh, 2, 120, 6, 120]]
    seeds += [[x, y, bw, bh] + list(rng.uniform(0, 120, 4)) for _ in range(7)]
    best, bestv = None, None
    for v0 in seeds:
        r = minimize(neg_iou, np.array(v0, dtype=float), method="Powell",
                     options={"maxiter": 60000, "xtol": 0.05, "ftol": 1e-9})
        if best is None or r.fun < best:
            best, bestv = r.fun, r.x
    box = [int(round(v)) for v in bestv[:4]]
    radii = [float(max(0.0, v)) for v in bestv[4:8]]
    m = raster((h, w), box, radii)
    iou = np.logical_and(m, mask).sum() / np.logical_or(m, mask).sum()
    return {"box": box, "radii": [round(r, 1) for r in radii], "iou": round(float(iou), 4)}


# --------------------------------------------------------------------- geometry


def measure(reference):
    """Fills ALPHA and FIT from the reference sheet."""
    ALPHA.update(ink_coverage(reference))
    presence = np.maximum(ALPHA["dark"], ALPHA["light"])
    names = ["LT", "RT", "LB", "RB"]
    for name, (x, y, w, h, mask) in zip(names, petal_mask_of(presence)):
        FIT[name] = fit_petal(mask, (x, y, w, h))
        print(f"  {name} box={FIT[name]['box']} radii={FIT[name]['radii']} iou={FIT[name]['iou']}")


S = MARK_HEIGHT_UNITS / 531.0


def canonical():
    """The exactly symmetric mark, averaged over the reference's own pairs."""
    g = {}
    g["PW"] = sum(FIT[k]["box"][2] for k in FIT) / 4 * S
    g["PH"] = sum(FIT[k]["box"][3] for k in FIT) / 4 * S
    g["GX"] = (FIT["RT"]["box"][0] - (FIT["LT"]["box"][0] + FIT["LT"]["box"][2])) * S
    g["GY"] = (FIT["LB"]["box"][1] - (FIT["LT"]["box"][1] + FIT["LT"]["box"][3])) * S
    g["R_SIDE"] = sum([FIT["LT"]["radii"][1], FIT["LT"]["radii"][3], FIT["RT"]["radii"][0],
                       FIT["RT"]["radii"][2], FIT["LB"]["radii"][0], FIT["LB"]["radii"][2],
                       FIT["RB"]["radii"][1], FIT["RB"]["radii"][3]]) / 8 * S
    g["R_INNER"] = sum([FIT["LT"]["radii"][2], FIT["RT"]["radii"][3], FIT["LB"]["radii"][1],
                        FIT["RB"]["radii"][0]]) / 4 * S
    g["MW"], g["MH"] = 2 * g["PW"] + g["GX"], 2 * g["PH"] + g["GY"]
    g["X0"], g["Y0"] = (CANVAS - g["MW"]) / 2.0, (CANVAS - g["MH"]) / 2.0
    return g


G = None


def rounded_rect(x, y, w, h, radii):
    rTL, rTR, rBR, rBL = [max(0.0, min(r, min(w, h) / 2.0)) for r in radii]
    n = lambda v: f"{v:.2f}"
    d = [f"M{n(x + rTL)},{n(y)}", f"L{n(x + w - rTR)},{n(y)}"]
    if rTR:
        d.append(f"A{n(rTR)},{n(rTR)} 0 0 1 {n(x + w)},{n(y + rTR)}")
    d.append(f"L{n(x + w)},{n(y + h - rBR)}")
    if rBR:
        d.append(f"A{n(rBR)},{n(rBR)} 0 0 1 {n(x + w - rBR)},{n(y + h)}")
    d.append(f"L{n(x + rBL)},{n(y + h)}")
    if rBL:
        d.append(f"A{n(rBL)},{n(rBL)} 0 0 1 {n(x)},{n(y + h - rBL)}")
    d.append(f"L{n(x)},{n(y + rTL)}")
    if rTL:
        d.append(f"A{n(rTL)},{n(rTL)} 0 0 1 {n(x + rTL)},{n(y)}")
    return "".join(d) + "Z"


# ------------------------------------------------------------------------- tone

SRC = {"A": "LT", "B": "RT"}


def petal_profile(variant, source):
    """The fold, as ink coverage measured across the petal's short axis."""
    a = ALPHA[source]
    src = FIT[SRC[variant]]
    box = src["box"]
    m = raster(a.shape, box, src["radii"])
    ys, xs = np.where(m)
    bx, by = int(xs.min()), int(ys.min())
    sub = a[by:ys.max() + 1, bx:xs.max() + 1]
    mm = m[by:ys.max() + 1, bx:xs.max() + 1]
    h2, w2 = mm.shape
    rr, cc = np.mgrid[0:h2, 0:w2]
    u, v = cc / max(w2 - 1, 1), rr / max(h2 - 1, 1)
    # The axis the shading runs along: across the diagonal that joins the petal's
    # sharp corner to its inner corner.
    t = (u - v) / 2.0 if variant == "A" else (-u - v) / 2.0 + 0.5
    if float(np.corrcoef(t[mm], sub[mm])[0, 1]) > 0:
        t = -t
    lo, hi = float(t[mm].min()), float(t[mm].max())
    edges = np.linspace(lo, hi, BINS + 1)
    stops = []
    for i in range(BINS):
        sel = mm & (t >= edges[i]) & (t < edges[i + 1] + (1e-9 if i == BINS - 1 else 0))
        stops.append(float(np.mean(sub[sel])) if sel.sum() else (stops[-1] if stops else 0.0))
    return stops, float(np.mean(sub[mm]))


def geometry_for(g, gutter_scale):
    gx, gy = g["GX"] * gutter_scale, g["GY"] * gutter_scale
    mw, mh = 2 * g["PW"] + gx, 2 * g["PH"] + gy
    x0, y0 = (CANVAS - mw) / 2.0, (CANVAS - mh) / 2.0
    return {"gx": gx, "gy": gy, "mw": mw, "mh": mh,
            "origin": {"A": (x0, y0), "B": (x0 + g["PW"] + gx, y0)},
            "half": f"rotate(180 {CANVAS / 2.0:.2f} {CANVAS / 2.0:.2f})"}


INK = {"dark": "#FFFFFF", "light": "#000000"}


def mark_document(source, mode, gutter_scale, profiles):
    """One geometry, drawn twice per petal under a half turn.

    A currentColor master carries the dark panel's fold, which is the panel where the
    shading is measurable; the ink colour is what the consumer controls.
    """
    g = G
    ink = INK.get(source, "currentColor")
    fold_ink = ink if ink in INK.values() else "currentColor"
    theme = source if source in INK else "dark"
    geo = geometry_for(g, gutter_scale)
    defs, body = [], []
    for variant in ("A", "B"):
        stops, mean = profiles[(variant, theme)]
        path = rounded_rect(geo["origin"][variant][0], geo["origin"][variant][1],
                            g["PW"], g["PH"],
                            [0.0, g["R_SIDE"], g["R_INNER"], g["R_SIDE"]] if variant == "A"
                            else [g["R_SIDE"], 0.0, g["R_SIDE"], g["R_INNER"]])
        if mode == "flat":
            # One weight per diagonal pair. The dim pair keeps a floor, because the
            # reference's own 0.24 disappears entirely at panel size.
            alpha = max(min(mean, 1.0), 0.36) if variant == "A" else 1.0
            body.append(f'<path d="{path}" fill-opacity="{alpha:.4f}"/>')
            body.append(f'<path d="{path}" transform="{geo["half"]}" fill-opacity="{alpha:.4f}"/>')
        else:
            ox, oy = geo["origin"][variant]
            if variant == "A":
                (x1, y1), (x2, y2) = (ox, oy + g["PH"]), (ox + g["PW"], oy)
            else:
                (x1, y1), (x2, y2) = (ox + g["PW"], oy + g["PH"]), (ox, oy)
            gid = f"fold-{variant}-{theme}"
            # A <stop> with no stop-color is black, whatever the group around it is
            # filled with: the gradient replaces the fill rather than modulating it. The
            # fold therefore has to name the master's own ink on every stop, or the
            # light-ink master rasterises as a black mark and -dark and -light come out
            # identical. currentColor is the neutral master's ink, and a renderer that
            # resolves it on the <stop> is the same one that resolves the group fill.
            defs.append(f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" '
                        f'x1="{x1:.2f}" y1="{y1:.2f}" x2="{x2:.2f}" y2="{y2:.2f}">'
                        + "".join(f'<stop offset="{i / (len(stops) - 1):.4f}" '
                                  f'stop-color="{fold_ink}" stop-opacity="{v:.4f}"/>'
                                  for i, v in enumerate(stops))
                        + "</linearGradient>")
            body.append(f'<path d="{path}" fill="url(#{gid})"/>')
            body.append(f'<path d="{path}" transform="{geo["half"]}" fill="url(#{gid})"/>')
    return (f'<?xml version="1.0" encoding="UTF-8"?>\n'
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS:.0f}" height="{CANVAS:.0f}" '
            f'viewBox="0 0 {CANVAS:.0f} {CANVAS:.0f}">\n<title>Mori Bloom</title>\n'
            f'<g fill="{ink}">' + "\n".join(body) + "</g>\n"
            f'<defs>{"".join(defs)}</defs>\n</svg>\n')


def main():
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    reference, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    print("fitting petals to the reference:")
    measure(reference)
    global G
    G = canonical()
    profiles = {(v, s): petal_profile(v, s) for v in ("A", "B") for s in ("dark", "light")}
    written = []
    for source in ("dark", "light"):
        for stem, mode, gs in (("mori-bloom", "tone", 1.0),
                               ("mori-bloom-symbolic", "flat", SYMBOLIC_GUTTER),
                               ("mori-bloom-micro", "flat", MICRO_GUTTER)):
            name = f"{stem}-{source}.svg"
            open(os.path.join(out, name), "w").write(mark_document(source, mode, gs, profiles))
            written.append(name)
    for stem, mode, gs in (("mori-bloom", "tone", 1.0),
                           ("mori-bloom-symbolic", "flat", SYMBOLIC_GUTTER),
                           ("mori-bloom-micro", "flat", MICRO_GUTTER)):
        open(os.path.join(out, f"{stem}.svg"), "w").write(
            mark_document("currentColor", mode, gs, profiles))
        written.append(f"{stem}.svg")
    with open(reference, "rb") as handle:
        digest = hashlib.sha256(handle.read()).hexdigest()
    with open(reference, "rb") as handle:
        header = handle.read(24)
    # A PNG's IHDR: width and height as big-endian 32-bit integers at offset 16.
    pixels = struct.unpack(">II", header[16:24]) if header[:8] == b"\x89PNG\r\n\x1a\n" else (0, 0)
    geom = {"reference": {"file": os.path.basename(reference), "sha256": digest,
                          "width": pixels[0], "height": pixels[1]},
            "canvas": CANVAS, "markHeightUnits": MARK_HEIGHT_UNITS,
            "petalW": round(G["PW"], 2), "petalH": round(G["PH"], 2),
            "gutterX": round(G["GX"], 2), "gutterY": round(G["GY"], 2),
            "sideRadius": round(G["R_SIDE"], 2), "innerRadius": round(G["R_INNER"], 2),
            "markW": round(G["MW"], 2), "markH": round(G["MH"], 2),
            "symbolicGutterScale": SYMBOLIC_GUTTER, "microGutterScale": MICRO_GUTTER,
            "referenceFit": FIT,
            "referenceIoU": {k: FIT[k]["iou"] for k in FIT}}
    json.dump(geom, open(os.path.join(out, "geometry.json"), "w"), indent=1)
    json.dump({f"{v}-{s}": {"profile": [round(x, 4) for x in profiles[(v, s)][0]],
                            "mean": round(profiles[(v, s)][1], 4)}
               for (v, s) in profiles},
              open(os.path.join(out, "tone.json"), "w"), indent=1)
    written += ["geometry.json", "tone.json"]
    print("wrote", " ".join(sorted(written)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
