#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
usage() { echo 'Usage: build.sh [debug|release] [native|universal2]' >&2; exit 2; }
configuration="${1:-debug}"
target="${2:-native}"
(( $# <= 2 )) || usage
case "$configuration" in debug|release) ;; *) usage;; esac
case "$target" in native|universal2) ;; *) usage;; esac
cd "$repo_dir"
source "$repo_dir/scripts/macos-sdk.sh"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
deployment="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
if [[ ! "$sdk_version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || (( ${sdk_version%%.*} < liquid_glass_sdk_major )); then
    echo "Liquid Glass requires macOS SDK $liquid_glass_sdk_major+ (found $sdk_version). Check DEVELOPER_DIR or xcode-select." >&2
    exit 1
fi
# Swift Build can pass the deployment target as both minOS and SDK even with --sdk.
# Supply the two actual versions separately at link time, then verify the Mach-O.
build_args=(-c "$configuration" --sdk "$sdk_path"
    -Xlinker -platform_version -Xlinker macos -Xlinker "$deployment" -Xlinker "$sdk_version")
mkdir -p "$repo_dir/build"
stage="$(mktemp -d "$repo_dir/build/.assemble.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle_dir="$stage/OpenSketch.app"
mkdir -p "$bundle_dir/Contents/MacOS" "$bundle_dir/Contents/Resources"
binary="$bundle_dir/Contents/MacOS/OpenSketch"
build_product() {
    swift build "${build_args[@]}" "$@" --product OpenSketch
    binary_dir="$(swift build "${build_args[@]}" "$@" --show-bin-path)"
}
if [[ "$target" == universal2 ]]; then
    # Swift Build can use the same Products path for different architectures.
    slices=()
    for arch in arm64 x86_64; do
        build_product --arch "$arch" --scratch-path "$repo_dir/.build/universal2/$arch"
        [[ "$(macos_binary_arch "$binary_dir/OpenSketch")" == "$arch" ]] || {
            echo "Expected a single $arch executable in $binary_dir" >&2; exit 1;
        }
        slices+=("$binary_dir/OpenSketch")
    done
    lipo -create "${slices[@]}" -output "$binary"
    [[ "$(macos_binary_arch "$binary")" == universal2 ]]
else
    build_product
    cp "$binary_dir/OpenSketch" "$binary"
fi
verify_macos_sdk "$binary" "$deployment" "$sdk_version"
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
