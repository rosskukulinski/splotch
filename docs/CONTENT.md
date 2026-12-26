# Coloring page content

Splotch has three sources of pages:

| Source | How many | Where |
| --- | --- | --- |
| **Bundled pages** | ~30 at launch, grows by pull request | `Content/pages/*.svg` + `Content/catalog.json` |
| **Magic pages** (procedural) | unlimited | `PageGenerator`: mandala, stained glass, bubbles, name art |
| **Imported pages** | whatever a parent adds | In-app import: any printable, scan or photo of line art |

The rest of this document is the authoring spec for bundled pages.

## Page format

Pages are a small subset of SVG (see `SVGLineArt` in ColoringKit for the exact list):

- `viewBox="0 0 1000 1000"`: square, y down.
- Elements: `g`, `path` (all commands, including arcs), `circle`, `ellipse`, `rect`,
  `line`, `polyline`, `polygon`.
- Attributes (inline or in `style`): `fill`, `stroke`, `stroke-width`, `fill-rule`,
  `stroke-linecap`, `stroke-linejoin`, `transform`.
- Color is binary. Anything dark renders as black ink, anything light as white.
  No gradients, no gray, no text, no `<use>`, no embedded images.

The app rasterizes a page to a 2048 px canvas, then labels every enclosed area as a
*region*. Tap-to-fill and "stay inside the lines" both depend on those regions, so:

> **Every area a child might want to color must be fully enclosed by lines (or the
> page edge).** A gap of even a pixel merges two areas into one.

## Style guide

- **Bold, even black outlines**, `stroke-linecap="round" stroke-linejoin="round"`.
  Line weight by difficulty:

  | Difficulty | Ages | `stroke-width` | Regions (rough) |
  | --- | --- | --- | --- |
  | `easy` | 2–5 | 11–14 | 3–60 |
  | `medium` | 5–8 | 8–10 | 10–160 |
  | `detailed` | 8+ | 5–7 | 30–900 |

- **Occlude with white fills.** Shapes are painted in document order, and a
  `fill="#fff"` shape hides everything drawn before it. Draw back-to-front: legs and
  tail first, body over them, face details last. Put `fill="#fff" stroke="#000"` on the
  root `<g>` and override per element.
- `fill="#000"` only for small solid accents (pupils, nostrils). Large black areas
  are no fun to color.
- **Open strokes are decoration.** A whisker or a smile line that doesn't close an
  area is fine; it just won't split a region.
- **Keep regions finger-sized.** Avoid slivers narrower than ~15 units, and keep
  enclosed areas on `easy` pages at least ~40×40 units. Where two outlines nearly
  touch, either let them overlap properly or leave a clear gap.
- **Composition:** the subject fills 70–85% of the page with ~40 units of margin.
  For scenes, run a ground or horizon line edge to edge (start below 0, end past 1000)
  so the sky and the ground are separate regions.
- **Appeal:** friendly faces, big eyes with a highlight, rounded shapes. A four-year-old
  should recognize the subject instantly.

## Content rules

- **Original artwork only.** No characters, logos or designs from existing media or
  brands, and no lookalikes. A generic friendly dinosaur is fine; a specific TV dinosaur
  is not.
- Kid-appropriate: nothing scary, violent or gross. Halloween is cute, not spooky.
- Show people inclusively: varied hair, faces and bodies. The skin-tone palette exists
  so kids can color people like themselves.
- No text, letters or numbers in the art. Name art is generated separately.
- Bundled pages are released under **CC0** (see `Content/LICENSE.md`).

## Checking a page

```sh
cd Packages/ColoringKit
swift build -c release
T=.build/release/pagetool

# Every region in its own tint: two areas sharing a tint means a gap in a line.
$T render ../../Content/pages/fish.svg /tmp/fish.png --regions
$T validate ../../Content/pages/*.svg

# Review many pages at once
$T sheet /tmp/sheet.png ../../Content/pages/*.svg --regions

# Whole catalog: ids, files, parsing, region-count ranges (CI runs this)
$T catalog ../../Content/catalog.json
```

`small=` counts regions under 900 px at 2048 px (about 15 pt on an iPad), which are
fiddly for small fingers. A few are fine (eye highlights); many means the page is too
busy for its difficulty.

## Adding a page to the catalog

1. Drop `Content/pages/<id>.svg` (lowercase, hyphenated id).
2. Add an entry to the right category in `Content/catalog.json`:

   ```json
   { "id": "fish", "title": "Friendly Fish", "file": "pages/fish.svg", "difficulty": "easy", "tags": ["ocean"] }
   ```

3. `pagetool catalog Content/catalog.json` must pass.

## Converting other line art

Any clean black-on-white raster converts with `potrace`, and the parser reads
potrace's output directly:

```sh
brew install potrace imagemagick
magick page.png -colorspace gray -threshold 55% page.pbm
potrace -s --turdsize 20 -o Content/pages/new-page.svg page.pbm
```

Then validate it like any other page. Traced pages tend to have tiny gaps, so check
the `--regions` render carefully. (Parents can also import printables straight into the
app; imported pages get a 1 px wall dilation that seals hairline gaps.)

## Scaling up the library

The plan for going from ~30 to several hundred pages without paying for content:

1. **Generate** candidates with an image model ("children's coloring book page, bold
   clean black outlines, closed shapes, no shading, no text, white background, cute
   friendly {subject}"), at a fixed seed per subject.
2. **Clean and trace:** threshold, remove specks, close small gaps (morphological
   close), then `potrace` to SVG.
3. **Validate automatically** with `pagetool validate` (region-count range for the
   target difficulty, no giant leaks, few tiny regions).
4. **Review by hand** on a `pagetool sheet` contact sheet. Reject anything off-model,
   creepy, or derivative of an existing character.
5. Commit the survivors with catalog entries.

Steps 2–4 are the same tooling used for hand-drawn pages, so no new code is needed.
