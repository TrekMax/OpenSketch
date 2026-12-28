#!/bin/bash
# Package the local Release app. Only signed-dmg and production contact Apple.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-dmg}"
usage() {
    echo "Usage: $0 dmg|signed-dmg|local|production [output-directory [vX.Y.Z]]" >&2
    exit 2
}
(( $# <= 3 )) || usage
case "$mode" in
    dmg|local) ;;
    signed-dmg)
        (( $# == 3 )) || usage
        : "${MACOS_P12_BASE64:?Missing MACOS_P12_BASE64}" "${MACOS_P12_PASSWORD:?Missing MACOS_P12_PASSWORD}"
        export -n MACOS_P12_BASE64 MACOS_P12_PASSWORD
        source "$repo/scripts/developer-id.sh"
        requirement="$(developer_id_requirement)"
        ;;
    production)
        : "${DEVELOPER_ID_APPLICATION:?Set DEVELOPER_ID_APPLICATION to a Developer ID Application identity}"
        : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile}"
        [[ "$DEVELOPER_ID_APPLICATION" == "Developer ID Application: "* ]] || exit 2
        ;;
    *) usage ;;
esac
source_app="$repo/build/OpenSketch.app"
default_out="$repo/build/releases"
if [[ "$mode" == dmg ]]; then default_out="$default_out/dmg"; fi
out="${2:-$default_out}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
stage="$(mktemp -d "$out/.package.XXXXXXXX")"
signing_dir=""
signing_keychain=""
cleanup() {
    local status=$?
    if [[ -n "$signing_dir" ]]; then cleanup_developer_id || status=1; fi
    rm -rf "$stage" || status=1
    exit "$status"
}
trap cleanup EXIT
app="$stage/OpenSketch.app"
codesign --verify --deep --strict "$source_app"
ditto "$source_app" "$app"
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
[[ "$(plutil -extract OpenSketchConfiguration raw "$plist")" == release ]] || {
    echo "Run scripts/build.sh release before packaging" >&2; exit 1;
}
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == org.opensketch.app ]] || exit 1
source "$repo/scripts/macos-sdk.sh"
verify_macos_sdk "$app/Contents/MacOS/OpenSketch" "$(plutil -extract LSMinimumSystemVersion raw "$repo/Resources/Info.plist")"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
[[ "$version" == "$(plutil -extract CFBundleShortVersionString raw "$repo/Resources/Info.plist")" ]] || exit 1
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
if (( $# == 3 )) && [[ "$3" != "v$version" ]]; then
    echo "Release tag must match the bundled version v$version." >&2
    exit 2
fi
cp "$repo/LICENSE" "$repo/THIRD_PARTY_NOTICES.md" "$app/Contents/Resources/"
binary="$app/Contents/MacOS/OpenSketch"
archs="$(macos_binary_arch "$binary")"
[[ "$archs" == arm64 || "$archs" == universal2 ]] || {
    echo "Intel Macs use Universal 2. Run scripts/build.sh release universal2 before packaging." >&2
    exit 1
}
if [[ "$mode" == dmg || "$mode" == signed-dmg ]]; then
    if [[ "$mode" == signed-dmg ]]; then
        [[ "$archs" == universal2 ]] || { echo "Build Release universal2 before signing." >&2; exit 1; }
        [[ ! -e "$out/SHA256SUMS" ]] || { echo "Use a fresh signing directory." >&2; exit 1; }
        import_developer_id
        signing=(--sign "$identity" --timestamp)
    fi
    variants=(arm64)
    if [[ "$archs" == universal2 ]]; then variants+=(universal2); fi
    images=()
    for arch in "${variants[@]}"; do
        volume="$stage/$arch"
        copy="$volume/OpenSketch.app"
        executable="$copy/Contents/MacOS/OpenSketch"
        mkdir "$volume"
        ditto "$app" "$copy"
        if [[ "$archs" != "$arch" ]]; then
            lipo "$binary" -thin "$arch" -output "$executable"
        fi
        [[ "$(macos_binary_arch "$executable")" == "$arch" ]] || {
            echo "Unexpected executable architecture for $arch." >&2; exit 1;
        }
        verify_macos_sdk "$executable" "$(plutil -extract LSMinimumSystemVersion raw "$plist")"
        if [[ "$mode" == signed-dmg ]]; then
            codesign --force "${signing[@]}" --options runtime "$copy"
            codesign --verify --deep --strict --all-architectures -R="$requirement" "$copy"
        else
            codesign --force --sign - "$copy"
            codesign --verify --deep --strict --all-architectures "$copy"
        fi
        ln -s /Applications "$volume/Applications"

        # makehybrid adds FinderInfo to signed bundles, invalidating strict verification.
        image="OpenSketch-$version-$arch.dmg"
        hdiutil create -srcfolder "$volume" -volname OpenSketch -fs HFS+ -format UDZO -o "$stage/$image"
        if [[ "$mode" == signed-dmg ]]; then
            codesign "${signing[@]}" -i "org.opensketch.app.$arch.dmg" "$stage/$image"
            codesign --verify --strict -R="$requirement" "$stage/$image"
        fi
        hdiutil verify "$stage/$image"
        images+=("$image")
    done
    # Stapling changes the bytes. Only the notarization step can finalize signed images.
    if [[ "$mode" == dmg ]]; then
        (cd "$stage" && shasum -a 256 "${images[@]}" > SHA256SUMS)
        images+=(SHA256SUMS)
    fi
    for file in "${images[@]}"; do
        mv "$stage/$file" "$out/"
        echo "$out/$file"
    done
    exit 0
fi

# Preserve the explicit local replacement script and production notarization paths.
name="OpenSketch-$version-$archs-$mode.zip"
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
