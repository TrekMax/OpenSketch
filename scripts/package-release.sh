#!/bin/bash
# Package the local Release app. Only explicit production mode contacts Apple.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-local}"
usage() {
    echo "Usage: $0 local|production [output-directory [vX.Y.Z]]" >&2
    exit 2
}
(( $# <= 3 )) || usage
case "$mode" in
    local) ;;
    production)
        : "${DEVELOPER_ID_APPLICATION:?Set DEVELOPER_ID_APPLICATION to a Developer ID Application identity}"
        : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile}"
        [[ "$DEVELOPER_ID_APPLICATION" == "Developer ID Application: "* ]] || exit 2
        ;;
    *) usage ;;
esac
source_app="$repo/build/OpenSketch.app"
out="${2:-$repo/build/releases}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
stage="$(mktemp -d "$out/.package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/OpenSketch.app"
codesign --verify --deep --strict "$source_app"
ditto "$source_app" "$app"
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
[[ "$(plutil -extract OpenSketchConfiguration raw "$plist")" == release ]] || {
    echo "Run scripts/build.sh release before packaging" >&2; exit 1;
}
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == org.opensketch.app ]]
source "$repo/scripts/macos-sdk.sh"
verify_macos_sdk "$app/Contents/MacOS/OpenSketch" "$(plutil -extract LSMinimumSystemVersion raw "$repo/Resources/Info.plist")"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
[[ "$version" == "$(plutil -extract CFBundleShortVersionString raw "$repo/Resources/Info.plist")" ]]
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
if (( $# == 3 )) && [[ "$3" != "v$version" ]]; then
    echo "Release tag must match the bundled version v$version." >&2
    exit 2
fi
archs="$(lipo -archs "$app/Contents/MacOS/OpenSketch" | tr ' ' '-')"
name="OpenSketch-$version-$archs-$mode.zip"
cp "$repo/LICENSE" "$repo/THIRD_PARTY_NOTICES.md" "$app/Contents/Resources/"
if [[ "$mode" == production ]]; then
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$app"
    codesign --verify --deep --strict -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
    ditto -c -k --keepParent "$app" "$stage/submission.zip"
    xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$stage/notary.json"
    [[ "$(plutil -extract status raw "$stage/notary.json")" == Accepted ]] || { cat "$stage/notary.json" >&2; exit 1; }
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$stage/$name"
(cd "$stage" && shasum -a 256 "$name" > "$name.sha256")
if [[ "$mode" == local ]]; then
    "$repo/scripts/make-local-installer.sh" "$stage/$name"
    mv "$stage/Install-OpenSketch.command" "$out/"
fi
mv "$stage/$name" "$stage/$name.sha256" "$out/"
echo "$out/$name"
