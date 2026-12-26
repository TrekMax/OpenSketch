#!/bin/bash
# Smoke-test or install a trusted ZIP produced by package-release.sh on this Mac.
set -euo pipefail
[[ $# -ge 1 && $# -le 2 ]] || { echo "Usage: $0 archive.zip [destination directory]" >&2; exit 2; }
archive="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
destination="${2:-$HOME/Applications}"
mkdir -p "$destination"
target="$destination/OpenSketch.app"
if [[ -e "$target" || -L "$target" ]]; then
    echo "Existing destination preserved: $target" >&2
    exit 1
fi
expected="$(awk 'NR==1 {print $1}' "$archive.sha256")"
[[ "$expected" =~ ^[[:xdigit:]]{64}$ && "$expected" == "$(shasum -a 256 "$archive" | cut -d' ' -f1)" ]] || {
    echo "Archive checksum mismatch" >&2; exit 1;
}
stage="$(mktemp -d "$destination/.opensketch.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto -x -k "$archive" "$stage"
app="$stage/OpenSketch.app"
[[ ! -L "$app" && -x "$app/Contents/MacOS/OpenSketch" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == org.opensketch.app ]]
codesign --verify --deep --strict "$app"
mv -n "$app" "$target"
[[ ! -e "$app" ]]
echo "$target"
