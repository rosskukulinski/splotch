# Splotch

A free, open-source coloring and sketching app for kids on iPad. No ads, no
subscriptions, no accounts, no network.

<p align="center">
  <img src="docs/images/home.png" width="49%" alt="Splotch home screen: recent artworks and page categories">
  <img src="docs/images/canvas.png" width="49%" alt="Coloring the cat page with fills and crayon">
</p>

- **30 hand-made coloring pages** across animals, the ocean, dinosaurs and
  magic, vehicles, sunny days, treats, holidays and big scenes.
- **Magic pages** that are new every time: mandalas, stained glass, bubbles,
  and a page made from your kid's name.
- **Real tools**:
  - tap-to-fill (always *under* the crayon);
  - crayon with paper grain, marker, pencil, paint, rainbow and glitter brushes;
  - stamps and an eraser;
  - Apple Pencil pressure.
- **Magic lines** keep color inside the shape a stroke starts in.
- **Forgiving**: unlimited undo, *Start over* is undoable too, and every page
  autosaves to the gallery.
- **Bring your own page**: import a printable or a photo of a drawing and color
  it in.
- **Grown-up controls**: a parent gate guards deleting, sharing and settings.
  There's an optional Pencil-only mode.

> **Status: early (v0.1).** The engine is unit-tested, CI builds the iPad app,
> and its UI has been exercised end to end as a Mac Catalyst build (that's where
> these screenshots come from). It hasn't run on a real iPad yet. Issues and pull
> requests are welcome.

![The bundled coloring pages](docs/images/pages.png)

## Install it on your iPads

Splotch isn't on the App Store. You build it yourself and install it either from
Xcode or over the air with [`scottwater/ota`](https://github.com/scottwater/ota),
a tiny self-hosted install server on Cloudflare. Tapping **Install** in Safari is
all each iPad needs.

**[docs/DISTRIBUTION.md](docs/DISTRIBUTION.md)** walks through both routes.

## Develop

| Command | Needs | Does |
|---|---|---|
| `make check` | Command Line Tools | Runs `lint`, `test`, `pages` and `typecheck`, stopping at the first failure |
| `make lint` | Command Line Tools | Checks Swift style with `swift format` and the settings in `.swift-format` |
| `make test` | Command Line Tools | Runs the ColoringKit engine tests (Swift Testing) |
| `make coverage` | Command Line Tools | Runs the same tests and prints line coverage per engine file |
| `make pages` | Command Line Tools | Validates every bundled page and the catalog |
| `make typecheck` | Command Line Tools | Type-checks the iPad app against the Mac Catalyst SDK |
| `make project` | XcodeGen | Generates `Splotch.xcodeproj` from `project.yml` |
| `make build-sim` | Xcode | Builds for the iPad simulator |
| `make publish` | Xcode + `ota` | Archives, signs and uploads a build |

```
App/                    SwiftUI + UIKit app (iPadOS 17+)
Packages/ColoringKit/   Engine: SVG parsing, regions, brushes, fill, undo,
                        generators, storage — plus the `pagetool` CLI
Content/                catalog.json + pages/*.svg (CC0)
docs/                   DESIGN.md · CONTENT.md · DISTRIBUTION.md
```

The whole engine works without UIKit, so most changes can be built and tested on
any Mac. `pagetool` renders pages, validates them, makes contact sheets, and runs
a scripted demo of every tool:

```sh
cd Packages/ColoringKit
swift run pagetool validate ../../Content/pages/*.svg
swift run pagetool sheet /tmp/sheet.png ../../Content/pages/*.svg --regions
swift run pagetool demo ../../Content/pages/fish.svg /tmp/demo.png
```

[docs/DESIGN.md](docs/DESIGN.md) covers the architecture: the layer model,
region labeling, brushes, tiled rendering, undo and persistence.

## Add coloring pages

Pages are small SVG files in a strict subset (1000×1000 viewBox, black outlines,
white fills to hide overlaps). [docs/CONTENT.md](docs/CONTENT.md) has the style
guide, the validation rules, and a recipe for converting scanned drawings.
Contributions must be your own original work. Pages are CC0.

## License

Code: [MIT](LICENSE). Coloring pages: [CC0](Content/LICENSE.md).
