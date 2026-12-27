# Working on Splotch

Notes for agents (and people) changing this repo. The README says what the
app is and how it's installed; `docs/DESIGN.md` is the architecture reference
(layers, regions, brushes, undo, persistence) and `docs/CONTENT.md` the spec
for coloring pages. Splotch is an iPad coloring app for kids: a SwiftUI/UIKit
shell in `App/` over `ColoringKit`, a UIKit-free Swift package that does all
the work (SVG parsing, region labeling, brushes, fill, undo, generators,
storage). It makes no network calls and has no accounts; keep it that way.

## Build and test

CI (`.github/workflows/ci.yml`, workflow `CI`) runs two jobs on `macos-latest`:

- `Engine tests + page validation`: `make lint`, `scripts/coverage.sh`
  (`swift test` in `Packages/ColoringKit`, plus a line-coverage table in the
  log and the job summary; no threshold), then
  `swift run -c release pagetool catalog ../../Content/catalog.json`.
- `Build iPad app (simulator, unsigned)`: `xcodegen generate`, then
  `xcodebuild build -project Splotch.xcodeproj -scheme Splotch
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO`.

A PR merges when both are green and the reviewer agent's LGTM is on the head
commit; the `agent-dispatch/merge-gate` status that the `main` ruleset
requires is set by the merge gate at that moment, never by hand.

Run `make check` before pushing. The Command Line Tools are enough for
everything but the app build:

```sh
make check       # lint, test, pages and typecheck; stops at the first failure
make lint        # swift format lint --strict, settings in .swift-format
make test        # the engine tests (Swift Testing; about 20 s from cold)
make coverage    # the same tests plus line coverage per engine file, as CI runs them
make pages       # CI's pagetool catalog: 0 errors is the bar, warnings are not fatal
make typecheck   # type-checks App/ against the Mac Catalyst SDK (stand-in for the CI build)
make build-sim   # the real CI build; needs full Xcode and XcodeGen
```

`make typecheck` (`scripts/typecheck-app.sh`) is an approximation: it swaps
`@State` for the property wrapper because the SwiftUI macro plugin ships only
with Xcode, and it compiles against Catalyst interfaces. It finds most
mistakes in `App/`, not all. If you changed `App/` and can't run
`make build-sim`, say so in the PR.

## Layout

- `Packages/ColoringKit/Sources/ColoringKit`: the engine. `SVGParser` ->
  `LineArt` -> `PreparedPage` (coverage + `RegionMap`); `ColoringSession`
  (layers, brushes, fill, stamps, undo); `Generators`; `Catalog`;
  `ArtworkStore`; `Raster` / `Snapshot` (PNG, tiles).
- `Packages/ColoringKit/Sources/pagetool`: the CLI CI uses (`validate`,
  `catalog`, `render --regions`, `sheet`, `demo`).
- `Packages/ColoringKit/Tests/ColoringKitTests`: Swift Testing suites.
  `TestSupport.swift` has `squareArt()`, `pixel()` and `repositoryRoot`.
- `App/`: `AppModel` (catalog, store, the open canvas), `Canvas/`
  (`CanvasController` owns tools, undo and autosave; `CanvasView` is the UIKit
  touch and tile layer), `Screens/`, `Components/` (parent gate, theme).
- `Content/`: `catalog.json` + `pages/*.svg`, bundled as a folder reference.
- `Config/`: `App.xcconfig` with `#include? "Local.xcconfig"` for the
  developer's team and bundle prefix (git-ignored). `project.yml` is the
  XcodeGen spec; `Splotch.xcodeproj` is generated and never committed.

## Things to get right

- **Engine logic goes in ColoringKit, with a test.** The package must keep
  building with Foundation, CoreGraphics, CoreText and ImageIO only: an
  `import UIKit` or SwiftUI there breaks `make test` on a plain Mac.
- **Two language modes.** ColoringKit is Swift 6 (`swift-tools-version:
  6.0`, strict concurrency: types crossing tasks are `Sendable`, or
  `@unchecked Sendable` with a comment saying why); the app target is
  `SWIFT_VERSION: "5.0"` in `project.yml`. Don't flip either to silence a
  warning.
- **CI's compiler is older than yours.** `macos-latest` lags the current
  Xcode; commit `2cae4ca` fixed an "unable to type-check this expression in
  reasonable time" error that only CI hit (`Brushes.swift`). Keep literal-heavy
  expressions and closures with mixed numeric types split into typed
  statements, and treat a local pass as necessary, not sufficient.
- **Pages are validated mechanically.** A new or edited SVG follows
  `docs/CONTENT.md` (1000x1000 viewBox, closed black outlines, white fills to
  hide overlaps, no text or brands, original CC0 work) and needs a
  `catalog.json` entry. `make pages` must stay at 0 errors; a region-count
  warning means the `difficulty` is wrong or a line has a gap, which
  `pagetool render <page> out.png --regions` shows. `bundledCatalogIsValid`
  in the tests also reads the real catalog.
- **Region and brush constants are tuned together.** Wall threshold 128,
  `minRegionArea` 24, fill snap 14 px / 6 px, 3 px mask growth, 2048 px
  canvas, 8x8 tiles of 256 px (all in `docs/DESIGN.md`). Change one only with
  a test that shows why, and update DESIGN.md in the same PR.
- **Determinism is a feature.** Generators and the rainbow and glitter
  brushes draw from the seeded SplitMix64 RNG, and `meta.json` stores a page
  *source* (id, or generator + seed + text), not the line art. A change that
  makes the same seed draw differently silently alters every saved artwork.
- **Saving is chained and atomic.** `ArtworkStore` writes with `.atomic`;
  `CanvasController` queues saves on `saveChain` and writes nothing before
  the first mark. Don't add a second save path.
- **Parent gate and privacy.** Delete, share, settings and the update link
  sit behind `ParentGate`. Nothing may add a network call, analytics, or a
  URL the app opens on its own.

## Definition of done

- `make check` passes; CI's two jobs are green.
- Engine changes come with Swift Testing cases; UI-only changes say in the PR
  how they were exercised (simulator or Catalyst build).
- No secrets or personal signing data: `Config/Local.xcconfig`, team IDs and
  real hostnames stay out; docs use `com.example` and `ota.example.com`.
- One focused diff; no reformatting of files you didn't otherwise change.
  `swift format -i <files>` fixes most lint findings (4 spaces, 140 columns).
- `docs/DESIGN.md` and `docs/CONTENT.md` are updated with any behaviour they
  describe.
- The PR body says which of the commands above were run.
