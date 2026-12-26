#!/usr/bin/env bash
# Type-checks the iOS app without Xcode, against the Mac Catalyst interfaces that
# ship in the Command Line Tools macOS SDK. A fast local sanity check only: CI does
# the real iOS build (see .github/workflows/ci.yml).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun --show-sdk-path)"
FRAMEWORKS="$SDK/System/iOSSupport/System/Library/Frameworks"
TARGET="arm64-apple-ios17.0-macabi"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ ! -d "$FRAMEWORKS/UIKit.framework" ]; then
  echo "This SDK has no Mac Catalyst UIKit; install Xcode and use 'make build-sim' instead." >&2
  exit 1
fi

# 1. ColoringKit as a Catalyst module.
swiftc -emit-module -module-name ColoringKit -target "$TARGET" -sdk "$SDK" -Fsystem "$FRAMEWORKS" \
  -swift-version 6 -emit-module-path "$WORK/ColoringKit.swiftmodule" \
  "$ROOT"/Packages/ColoringKit/Sources/ColoringKit/*.swift

# 2. The app. SwiftUI's `@State` is a macro whose plugin ships only with Xcode, so
#    swap in the property wrapper it expands to. Paths in errors are under app/.
(cd "$ROOT/App" && find . -name '*.swift') | while read -r file; do
  mkdir -p "$WORK/app/$(dirname "$file")"
  sed 's/@State /@_CheckState /g' "$ROOT/App/$file" > "$WORK/app/$file"
done
printf 'import SwiftUI\ntypealias _CheckState = SwiftUI.State\n' > "$WORK/app/_CheckState.swift"

find "$WORK/app" -name '*.swift' -print0 | xargs -0 swiftc -typecheck -module-name Splotch \
  -target "$TARGET" -sdk "$SDK" -Fsystem "$FRAMEWORKS" -I "$WORK" -swift-version 5 2>&1 \
  | sed "s#$WORK/app/#App/#g"
status=${PIPESTATUS[1]}
[ "$status" -eq 0 ] && echo "App type-checks against Mac Catalyst (iOS 17 API)."
exit "$status"
