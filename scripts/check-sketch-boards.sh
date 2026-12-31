#!/bin/bash
# Compare one .sketch archive to an independent export from Sketch.
set -euo pipefail
if [[ $# -lt 1 || ! -f "$1" ]]; then
    echo 'Usage: scripts/check-sketch-boards.sh document.sketch [max-mae [swift test options...]]' >&2
    exit 2
fi
file="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
tool="${SKETCHTOOL:-/Applications/Sketch.app/Contents/MacOS/sketchtool}"
[[ -x "$tool" ]] || { echo 'Set SKETCHTOOL to the installed sketchtool executable.' >&2; exit 2; }
mkdir -p build
out="$(mktemp -d "$PWD/build/board-check.XXXXXXXX")"
echo "Local results: $out" >&2
"$tool" export frames "$file" --formats=png --scales=1 --use-id-for-name --include-components \
    --cropped --serial --output="$out/reference" >"$out/sketch.log"
# Only pass explicit source IDs, so annotations and slices outside frames
# do not turn into additional comparison targets.
export OPENSKETCH_BOARD_IDS="$(find "$out/reference" -iname '*.png' -exec basename {} .png \; | paste -sd ',' -)"
[[ -n "$OPENSKETCH_BOARD_IDS" ]] || { echo 'No frames exported.' >&2; exit 1; }
export OPENSKETCH_BOARD_INPUT="$file" OPENSKETCH_BOARD_OUTPUT="$out/rendered"
unset OPENSKETCH_BOARD_SNAPSHOT OPENSKETCH_KIT_AUDIT
swift test "${@:3}" --no-parallel --filter SketchBoardRenderTests >"$out/renderer.log" 2>&1 || {
    tail -20 "$out/renderer.log" >&2
    exit 1
}
swiftc -O scripts/compare-sketch-boards.swift -o "$out/compare"
"$out/compare" "$out/reference" "$out/rendered" --max-mae "${2:-255}" >"$out/results.csv"
