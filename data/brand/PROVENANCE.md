# Where these files come from

Nine SVGs, two JSON records, one raster. The eleven files in this directory are the
Mori Bloom: every surface in Mori that carries a mark asks
`cutefish::ui::branding::markFile()` for one of them, so the menu bar, the About page,
the login and lock screens, the boot splash, the boot menu and the terminal banner
draw the same measured artwork rather than nine hand-copied recollections of it.

## The reference

`source/mori-bloom-reference.png` is the sheet the developer approved for Mori 1.4 and
is reproduced here unchanged.

| | |
|---|---|
| Size | 886 x 1774 px, RGBA |
| SHA-256 | `8e1c21b73cd0399cc74880caa1edffa726858d4160053826a40d26b8d3ef6b0d` |
| Contents | the mark twice: a dark panel on a black field, a light panel on a near-white field |

The sheet is the master. It is not to be redrawn, reinterpreted, cleaned up,
re-symmetrised by eye or replaced by a rendering of itself, and a change to the mark
means a **new reference from the developer** followed by a regeneration - not an edit to
a generated file. Its geometry is in `geometry.json` and its ink in `tone.json`, both of
which the generator writes from the sheet.

## The masters

`scripts/generate-identity.py` measures the sheet and writes the eleven files:

```console
$ python3 scripts/generate-identity.py data/brand/source/mori-bloom-reference.png data/brand
```

It recovers ink coverage by un-premultiplying each panel against that panel's own field,
fits a rounded rectangle to each of the four petals by maximising IoU, averages the fits
over the reference's own 180-degree pairs so the result is exactly symmetric, and carries
the fold inside each petal as measured gradient stops. It needs numpy, scipy and
scikit-image.

Every fold stop names the master's own ink. This is not decoration: a `<stop>` with no
`stop-color` is **black**, because a gradient replaces the fill of the path it is applied
to instead of shading the group around it, so a light-ink master whose stops carried only
`stop-opacity` rasterised as a black mark and `-dark` came out the file `-light` already
was. The 1.4 boot splash was the surface that showed it — the field went pure black and
the bloom went with it. `scripts/check-identity.py` and
`tests/branding_test.cpp::AFoldStopThatNamesNoColourWouldPaintTheMarkBlack` now both
inspect the stops, and a flat (`-symbolic`, `-micro`) master is checked to carry no
gradient at all. The committed SVGs are byte for byte what it writes - `tests/branding_test.cpp`
and a regeneration diff both say so - and the three variants (tone, symbolic, micro) differ
only in the gutter opening that a rasterisation test at 22 px and 16 px showed to be
necessary, because the reference's own 4 % gutter is half a pixel there and the four petals
collapse into one mass.

## Licence and provenance

- The Mori Bloom is original artwork of Mori OS. It is not derived from any third-party
  image, from the Cutefish desktop's eye logo, or from the `artwork/svg` masters that
  `mori-boot-theme` held before 1.4 - those were a different, invented mark (four elliptical
  petals at 0, 90, 180 and 270 degrees under a sage gradient) and they were deleted rather
  than merged. The geometry here is measured from the developer's sheet, which is why the
  two do not agree.
- These files are distributed with `cutefish-toolkit` under the toolkit's BSD-3-Clause
  licence (see `LICENSE` at the repository root). Nothing here is copied from a
  GPL-licensed component, and nothing here is installed by one: the earlier cross-repo
  copy of the bloom in `mori-settings` was deleted for this reason.
- The reference sheet is supplied by the developer, who holds its rights, for use as Mori's
  identity.
- `source/` is **not installed**. `src/CMakeLists.txt` installs the eleven files by name, so
  a package carries the masters and the two records and no raster.

## Checking it

A change to this directory has to pass three questions:

1. Is `geometry.json` still what the reference measures? Regenerate and diff.
2. Does every consumer still resolve the same directory? `markDirectory()` searches
   `$MORI_BRAND_DIR` first, then the directory this build was configured to install into
   (`MORI_BRAND_INSTALL_DIR`), then `/usr/local/share/mori/brand`, then
   `/usr/share/mori/brand`, in that order, on every call and with nothing cached - a
   component started before the environment was in place must not freeze the wrong answer.
   `artwork/brand.py` in `mori-boot-theme` mirrors the installed half of that list, and
   that repository's `ci-brand.sh` fails if the two orders drift.
3. Does a surface that cannot find the set draw *nothing*? It must. `markFile()` returns the
   empty string for that, and a placeholder mark is the inconsistency this directory exists
   to remove.
