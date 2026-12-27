#!/usr/bin/env bash
# Lints the repo's Swift files with the toolchain's own `swift format` and the
# settings in .swift-format. Covers tracked files and new ones not yet added to
# git, but not ignored ones (.build). Exits non-zero on any finding.
set -euo pipefail

cd "$(dirname "$0")/.."

list="$(git -c core.quotePath=off ls-files --cached --others --exclude-standard -- '*.swift')"

files=()
while IFS= read -r file; do
  # git still lists a file that was deleted or moved without `git add`.
  if [ -f "$file" ]; then files+=("$file"); fi
done <<< "$list"

if [ "${#files[@]}" -eq 0 ]; then
  echo "No Swift files to lint" >&2
  exit 1
fi

swift format lint --strict --parallel "${files[@]}"
echo "${#files[@]} Swift files pass swift format lint."
