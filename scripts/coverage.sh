#!/usr/bin/env bash
# Runs the ColoringKit tests with coverage and prints line coverage per engine
# source file as a markdown table. In CI the table also goes to the job summary.
# Exits non-zero, without a table, when a test fails.
set -euo pipefail

cd "$(dirname "$0")/../Packages/ColoringKit"

swift test --enable-code-coverage
report="$(swift test --show-codecov-path)"

# The report also covers the test files and SwiftPM's generated entry point under
# .build; only the engine's own sources count here.
rows="$(jq -r '
  .data[0].files[]
  | select(.filename | contains("/Packages/ColoringKit/Sources/ColoringKit/"))
  | [(.filename | sub(".*/Sources/ColoringKit/"; "")), .summary.lines.covered, .summary.lines.count]
  | @tsv' "$report" | LC_ALL=C sort)"

if [ -z "$rows" ]; then
  echo "No ColoringKit sources in the coverage report at $report" >&2
  exit 1
fi

table="$(awk -F '\t' '
  function percent(covered, count) { return count ? sprintf("%.1f%%", 100 * covered / count) : "n/a" }
  BEGIN { print "| File | Line coverage | Lines |"; print "|---|---:|---:|" }
  { printf "| `%s` | %s | %d/%d |\n", $1, percent($2, $3), $2, $3; covered += $2; count += $3 }
  END { printf "| **ColoringKit total** | **%s** | %d/%d |\n", percent(covered, count), covered, count }
' <<< "$rows")"

printf '\n%s\n' "$table"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '### Engine test coverage\n\n%s\n' "$table" >> "$GITHUB_STEP_SUMMARY"
fi
