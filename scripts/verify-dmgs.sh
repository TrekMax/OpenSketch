#!/bin/bash
# Verify the three release images and copy the mounted apps into an isolated test directory.
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: $0 image-directory test-directory" >&2; exit 2; }
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/macos-sdk.sh"
assets="$(cd "$1" && pwd)"
mkdir -p "$2"
dest="$(cd "$2" && pwd)"
version="$(plutil -extract CFBundleShortVersionString raw "$repo/Resources/Info.plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$repo/Resources/Info.plist")"
prefix="OpenSketch-$version"
(cd "$assets" && shasum -a 256 "$prefix-arm64.dmg" "$prefix-x86_64.dmg" "$prefix-universal2.dmg" | cmp - SHA256SUMS)

verify_image() (
    arch="$1"
    volume="$(mktemp -d "$dest/.volume.XXXXXXXX")"
    target="$dest/$arch/OpenSketch.app"
    [[ ! -e "$target" && ! -L "$target" ]] || { echo "Existing test copy: $target" >&2; exit 1; }
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$volume" "$assets/$prefix-$arch.dmg"
    trap 'hdiutil detach "$volume"; if [[ -d "$volume" ]]; then rmdir "$volume"; fi' EXIT
    [[ "$(readlink "$volume/Applications")" == /Applications ]]
    mkdir -p "$dest/$arch"
    ditto "$volume/OpenSketch.app" "$target"
    binary="$target/Contents/MacOS/OpenSketch"
    [[ -x "$binary" && "$(macos_binary_arch "$binary")" == "$arch" ]]
    [[ "$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")" == "$version" ]]
    codesign --verify --deep --strict --all-architectures "$target"
    verify_macos_sdk "$binary" "$minimum"
)
for arch in arm64 x86_64 universal2; do verify_image "$arch"; done
