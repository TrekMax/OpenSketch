#!/bin/bash
# Verify both release images and copy the mounted apps into an isolated test directory.
set -euo pipefail
[[ $# == 2 || ( $# == 3 && "$3" == notarized ) ]] || {
    echo "Usage: $0 image-directory test-directory [notarized]" >&2; exit 2;
}
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/macos-sdk.sh"
mode="${3:-test}"
if [[ "$mode" == notarized ]]; then
    source "$repo/scripts/developer-id.sh"
    requirement="$(developer_id_requirement)"
fi
assets="$(cd "$1" && pwd)"
mkdir -p "$2"
dest="$(cd "$2" && pwd)"
version="$(plutil -extract CFBundleShortVersionString raw "$repo/Resources/Info.plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$repo/Resources/Info.plist")"
prefix="OpenSketch-$version"
images=("$prefix-arm64.dmg" "$prefix-universal2.dmg")
(cd "$assets" && shasum -a 256 "${images[@]}" | cmp - SHA256SUMS)

verify_app_signature() {
    local options=(--verify --deep --strict --all-architectures --verbose=2)
    if [[ "$mode" == notarized ]]; then options+=(-R="$requirement"); fi
    codesign "${options[@]}" "$1"
}

verify_image() (
    arch="$1"
    volume="$(mktemp -d "$dest/.volume.XXXXXXXX")"
    target="$dest/$arch/OpenSketch.app"
    [[ ! -e "$target" && ! -L "$target" ]] || { echo "Existing test copy: $target" >&2; exit 1; }
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$volume" "$assets/$prefix-$arch.dmg"
    trap 'hdiutil detach "$volume"; if [[ -d "$volume" ]]; then rmdir "$volume"; fi' EXIT
    [[ "$(readlink "$volume/Applications")" == /Applications ]] || exit 1
    # Check the actual distribution, then the unmodified copy a user would install.
    verify_app_signature "$volume/OpenSketch.app"
    mkdir -p "$dest/$arch"
    ditto "$volume/OpenSketch.app" "$target"
    binary="$target/Contents/MacOS/OpenSketch"
    [[ -x "$binary" && "$(macos_binary_arch "$binary")" == "$arch" ]] || {
        echo "Missing or incorrect executable for $arch." >&2; exit 1;
    }
    [[ "$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")" == "$version" ]] || exit 1
    verify_app_signature "$target"
    if [[ "$mode" == notarized ]]; then spctl --assess --type execute --verbose=2 "$target"; fi
    verify_macos_sdk "$binary" "$minimum"
)
for arch in arm64 universal2; do verify_image "$arch"; done
