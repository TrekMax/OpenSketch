#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
configuration="${1:-debug}"
case "$configuration" in debug|release) ;; *) echo 'Usage: build.sh [debug|release]' >&2; exit 2;; esac
cd "$repo_dir"
swift build -c "$configuration" --product OpenSketch
binary_dir="$(swift build -c "$configuration" --show-bin-path)"
mkdir -p "$repo_dir/build"
stage="$(mktemp -d "$repo_dir/build/.assemble.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle_dir="$stage/OpenSketch.app"
mkdir -p "$bundle_dir/Contents/MacOS" "$bundle_dir/Contents/Resources"
cp "$binary_dir/OpenSketch" "$bundle_dir/Contents/MacOS/OpenSketch"
cp "$repo_dir/Resources/Info.plist" "$bundle_dir/Contents/Info.plist"
plutil -insert OpenSketchConfiguration -string "$configuration" "$bundle_dir/Contents/Info.plist"
cp "$repo_dir/Resources/AppIcon/AppIcon.icns" "$bundle_dir/Contents/Resources/AppIcon.icns"
cp "$repo_dir/scripts/opensketch-mcp.py" "$bundle_dir/Contents/Resources/opensketch-mcp.py"
resource_bundle="OpenSketch_OpenSketchUI.bundle"
if [ ! -d "$binary_dir/$resource_bundle" ]; then
    echo "Missing localization resource bundle: $binary_dir/$resource_bundle" >&2
    exit 1
fi
ditto "$binary_dir/$resource_bundle" "$bundle_dir/Contents/Resources/$resource_bundle"
# SwiftPM's native backend lowercases language identifiers. Bundle lookup
# uses the canonical spelling even on a case-insensitive volume.
catalog_root="$bundle_dir/Contents/Resources/$resource_bundle"
if [[ -d "$catalog_root/Contents/Resources" ]]; then catalog_root="$catalog_root/Contents/Resources"; fi
if [[ -d "$catalog_root/zh-hans.lproj" ]]; then
    mv "$catalog_root/zh-hans.lproj" "$stage/chinese.lproj"
    mv "$stage/chinese.lproj" "$catalog_root/zh-Hans.lproj"
fi
for language in en zh-Hans; do
    ditto "$repo_dir/Resources/$language.lproj" "$bundle_dir/Contents/Resources/$language.lproj"
done
codesign --force --sign - "$bundle_dir"
codesign --verify --strict "$bundle_dir"
output="$repo_dir/build/OpenSketch.app"
if [[ -e "$output" ]]; then mv "$output" "$stage/previous.app"; fi
if ! mv "$bundle_dir" "$output"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output"; fi
    exit 1
fi
echo "$output"
