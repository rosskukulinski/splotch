# Splotch design

Splotch is a coloring and sketching app for kids on iPad. It is free, works
offline, and is built to feel as good as the paid apps without their
subscriptions, ads, accounts or in-app purchases.

## Goals

- **Delightful for ages ~4–10.** Big targets, no reading required for the core
  loop (pick → color → done), and forgiving: unlimited undo, autosave, and
  "magic lines" that keep color inside the shape.
- **A wide, growing library**: hand-authored pages across eight categories, plus
  generators that make a new mandala, stained-glass window, bubble page or
  name page every time.
- **Real art tools**: tap-to-fill, crayon with paper grain, marker, pencil,
  paint, rainbow, glitter, stamps and an eraser, with Apple Pencil pressure.
- **Respect the family**: nothing leaves the iPad unless a grown-up passes the
  parent gate, and there are no network calls at all.
- **Cheap to keep running**: sideloaded over the air with
  [`scottwater/ota`](https://github.com/scottwater/ota), no App Store
  ([DISTRIBUTION.md](DISTRIBUTION.md)).

Non-goals for v1: iPhone layout, cloud sync, multiple kid profiles, social
features, layers UI, and color-by-number.

## Experience

### Screens

```
Home ─┬─ Keep coloring (recent artworks) ─────────────┐
      ├─ Pick a page → Category grid ─────────────────┤
      ├─ Magic pages (mandala, stained glass, …) ─────┼──▶ Canvas (full screen)
      ├─ Make your own (blank page, use a picture) ───┤
      ├─ My Art → Gallery (continue · copy · delete*) ┘
      └─ ⚙︎ Grown-up settings*            * behind the parent gate
```

- **Home** is one scrolling page of big picture cards. Section headers have
  icons, so pre-readers can navigate by picture.
- **Canvas** is a full-screen cover, so the edge-swipe "back" gesture can't fire
  mid-stroke.
  - The top bar has *Done* (saves, then closes), the *Magic lines* toggle, undo,
    redo, fit-to-screen, start over (confirmed, and still undoable) and share
    (gated).
  - A tool rail runs down the left.
  - The palette bar along the bottom has five palettes (rainbow, pastel, skin
    tones, nature, neon), a custom color picker, and four brush sizes. When the
    stamp tool is active it also shows the five stamp shapes.
- **Gallery** lists every artwork, newest first. Long-press offers *Make a
  copy* or *Delete*; deleting needs the parent gate.
- **Parent gate**: a single-digit multiplication question. It guards deleting,
  sharing and exporting, settings, and the update link.

### Gestures

| Input | Does |
|---|---|
| One finger or Apple Pencil | Colors with the current tool (fill and stamps act on tap) |
| Two fingers | Pan and pinch-zoom (up to 6× past fit) |
| *Pencil only* setting | Only the Pencil colors; one finger pans |

A stroke that turns into a two-finger gesture is cancelled cleanly. The zoom
gesture's first finger never leaves a dot behind.

### Tools

| Tool | Behavior |
|---|---|
| Fill | Tap a shape to flood it with color. Fill sits *under* crayon marks, so filling never covers coloring. |
| Crayon | Heavy paper grain, pressure changes width |
| Marker | Smooth, slightly translucent, constant opacity within a stroke (no "beading" where it overlaps itself) |
| Pencil | Thin, light grain, pressure-sensitive |
| Paint | Wide, solid, strongly pressure-sensitive |
| Rainbow | Hue cycles along the stroke |
| Glitter | Scatters sparkles along the stroke |
| Stamps | Star, heart, flower, sparkle, paw print |
| Eraser | Removes fill and marks (never the line art) |

**Magic lines** (on by default; parents can change the default) clips each stroke
and stamp to the region where it started. Kids can scribble fast and still stay
inside the lines.

## Content

- **Hand-authored pages** are SVG files in a small, strict subset (see
  [CONTENT.md](CONTENT.md)):
  - a `0 0 1000 1000` viewBox;
  - black outlines, with white fills used to hide overlapping lines;
  - no text and no brands.
  - Every page is original and dedicated to the public domain (CC0), so the
    library can grow by contribution.
- **Validation is mechanical.** `pagetool validate` rasterizes a page at canvas
  resolution, counts its closed regions, flags slivers too small to tap, and
  checks the count against the page's difficulty: easy 3–60 regions, medium
  10–160, detailed 30–900. CI runs it on every bundled page.
- **Generators** in `ColoringKit` produce endless deterministic pages from a seed:
  - mandalas from radial bands of petals, scallops, dots and zigzags;
  - stained glass from random chords inside a frame shape;
  - packed bubbles;
  - name art from rounded glyph outlines with star and heart doodles.
- **Imported pictures** (a printable or a photo of a drawing) get their lighting
  flattened (each spot is compared with the brightest paper near it, so shadows
  and the paper's edge don't turn into ink), are leveled to black-on-white, have
  their hairline gaps sealed, and then behave like any other page.

Growing the library needs a pipeline, not just more drawings: author or convert
pages (for example a `potrace` recipe for scanned art), then validate them, then
review a contact sheet. CONTENT.md has the details.

## Architecture

```
┌──────────────── App (SwiftUI + UIKit, iOS 17) ────────────────┐
│ Home · Category · Gallery · Settings · Parent gate            │
│ CanvasScreen (SwiftUI chrome)                                 │
│   └ CanvasController (@Observable: tools, undo, autosave)     │
│       └ CanvasScrollView / CanvasPageView (UIKit: touches,    │
│         zoom, 8×8 tile layers + line-art layer)               │
└──────────────────────────────┬────────────────────────────────┘
                               │
┌──────────── ColoringKit (Swift package, no UIKit) ─────────────┐
│ SVGParser → LineArt → PreparedPage (coverage, RegionMap)       │
│ ColoringSession (layers, brushes, fill, stamps, undo, tiles)   │
│ Generators · Palettes · Catalog · ArtworkStore · Snapshot      │
│ pagetool (CLI: render / validate / sheet / demo / icon)        │
└────────────────────────────────────────────────────────────────┘
```

All of the engine is in `ColoringKit`. It depends only on Foundation,
CoreGraphics, CoreText and ImageIO, so it builds and tests on macOS with the
Command Line Tools alone (`make test`). The app is a thin layer on top.

### Canvas model

The canvas is 2048 × 2048 px, laid out at 1024 pt (2 px per point at fit).
Layers, bottom to top:

1. **Paper**: a solid color.
2. **Fill**: tap-fill color, kept separate so fills go *under* crayon marks.
3. **Ink**: committed strokes and stamps.
4. **Live stroke**: the stroke in progress, drawn into its own buffer and
   composited at the brush's opacity. That's why a marker never darkens where it
   crosses itself.
5. **Line art**: black, with alpha = coverage. The view draws it as its own layer
   on top, so color can never cover a line.

### Regions and fill

When a page opens, the line art is rasterized to a coverage map. Two-pass
union-find connected-component labeling (4-connectivity, ink threshold 128) then
assigns every paper pixel a region ID.

- Regions smaller than 24 px are folded into the walls, so specks and
  anti-aliasing dust can't be targets.
- A fill tap that lands on a line snaps to the nearest region within 14 px
  (6 px for strokes and stamps).
- Fill and stay-in-lines masks grow 3 px into wall pixels only. Color tucks under
  the anti-aliased edge without leaking into the neighboring region.
- Blank pages have no region map. There, fill uses a scanline flood fill bounded
  by the kid's own marks (ink alpha ≥ 128).

### Brushes

Input points are smoothed with midpoint quadratic curves. Then each segment is
stamped as a capsule whose width comes from size × the brush's width scale ×
pressure. Grain is a tileable 256² noise texture. It modulates coverage at
composite time, which keeps it fixed to the paper rather than the stroke. The
rainbow and glitter brushes use a seeded RNG (SplitMix64), so redrawing a stroke
reproduces it exactly.

### Rendering

The page view holds 64 `CALayer` tiles, each 256 px square. After every input
event the session reports a dirty rect. Only the tiles it touches are
re-composited, in one integer-math pass over paper, fill, ink and the live
stroke, then swapped in with implicit animations disabled. A typical stroke
update touches 1–4 tiles.

### Undo

Every committed change records a dirty-rect patch of the affected layer(s),
LZ4-compressed. Undo and redo swap the patch with the current pixels. History
holds 40 steps or 128 MB, whichever limit it reaches first. *Start over* is
undoable too.

### Persistence

Each artwork is a folder in Application Support, so it's included in iCloud
device backups:

```
Artworks/<uuid>/meta.json    title, source, dates
               /fill.png     fill layer
               /ink.png      ink layer
               /thumb.png    512 px gallery thumbnail
               /lineart.png  imported pages only
```

`meta.json` stores the page *source*, not the line art itself: a page ID, a
generator plus seed and text, blank, or imported. Reopening rebuilds the line art
deterministically.

Autosave runs 1.5 s after the last change, when leaving the canvas, and when
the app goes to the background (under a background-task assertion). The
session hands immutable layer snapshots to an actor that PNG-encodes them off
the main thread. Saves are chained, so overlapping saves can't create duplicate
artworks. Nothing is written until the first mark, so browsing doesn't fill the
gallery with blank pages. The first save stores the whole artwork or nothing:
`meta.json` is written last (the gallery skips folders without one), and a
failed write removes the new folder, so a retry can't leave an empty duplicate.

### Budgets

- **Memory**: about 200 MB worst case (three 16 MB layers, the region map, tile
  images, and up to 128 MB of compressed undo). That's well within every
  iPadOS 17 device.
- **Opening a page**: rasterizing and labeling runs off the main thread. Engine
  tests prepare a 512 px page in tens of milliseconds; on-device timing at
  2048 px is still to be measured.
- **Compositing**: integer-only and per tile. Release builds are the reference;
  debug builds of the engine are noticeably slower.

## Testing

- `make test`: 57 Swift Testing cases covering:
  - SVG paths, arcs, transforms and styles, and the potrace output format;
  - 20,000 random SVG documents from a fixed seed, which must parse or throw an
    `SVGError`. `SPLOTCH_FUZZ_SECONDS=60 make test` keeps going for longer. Each
    document is written to a temp file first, so a crash leaves its input behind
    (the test prints the path);
  - region labeling (gaps, crosses, specks) and photo import under uneven
    lighting;
  - fill, stay-in-lines, eraser, undo/redo, blank-page flood fill and stamps;
  - snapshots and PNG round-trips;
  - generators (every generator makes a colorable page and is deterministic);
  - catalog validity;
  - the artwork store, including a first save that fails partway.
- `make coverage`: runs the same tests and prints line coverage per engine file.
  CI runs this one and puts the table in the job summary.
- `make pages`: validates every bundled page against its difficulty band.
- `pagetool demo`: exercises every brush, stamp, fill and undo/redo on a page
  and writes a PNG for visual review.
- `make typecheck`: type-checks the app against the Mac Catalyst SDK without
  Xcode.
- `make lint`: checks Swift style with `swift format`; CI runs it too.
- `make check`: runs lint, tests, page validation and the type-check in one go.
- CI also builds the app with the iOS simulator SDK.

## Roadmap

- Sounds and a little celebration when a page is finished.
- More pages: seasonal packs and a contributor guide with contact-sheet review.
- Apple Pencil hover preview and double-tap to switch to the eraser.
- Kid profiles (separate galleries per child).
- Color-by-number pages generated from the region map.
- Printing a finished page.
