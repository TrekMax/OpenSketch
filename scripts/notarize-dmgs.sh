#!/bin/bash
# Submit only the signed outer containers. SHA256SUMS marks a complete, stapled set.
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: $0 image-directory vX.Y.Z" >&2; exit 2; }
: "${ASC_KEY_BASE64:?Missing ASC_KEY_BASE64}" "${ASC_KEY_ID:?Missing ASC_KEY_ID}" "${ASC_ISSUER_ID:?Missing ASC_ISSUER_ID}"
export -n ASC_KEY_BASE64
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/developer-id.sh"
requirement="$(developer_id_requirement)"
version="$(plutil -extract CFBundleShortVersionString raw "$repo/Resources/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$2" == "v$version" ]] || exit 2
cd "$1"
[[ ! -e SHA256SUMS ]] || { echo "Use a fresh set of signed images." >&2; exit 1; }
images=()
for arch in arm64 universal2; do
    image="OpenSketch-$version-$arch.dmg"
    [[ -f "$image" && ! -L "$image" ]] || { echo "Missing or invalid $image." >&2; exit 1; }
    codesign --verify --strict -R="$requirement" "$image"
    images+=("$image")
done

private="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/notary.XXXXXXXX")"
trap 'rm -rf "$private"' EXIT
key="$private/AuthKey.p8"
(umask 077; printf '%s' "$ASC_KEY_BASE64" | base64 -D > "$key")
unset ASC_KEY_BASE64
auth=(--key "$key" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
result="$private/result.json"
for image in "${images[@]}"; do
    echo "Submitting $image"
    if ! xcrun notarytool submit "$image" "${auth[@]}" --wait --timeout 45m --output-format json > "$result"; then
        jq -r '.id // empty' "$result" >&2 || true
        exit 1
    fi
    jq '{id,status}' "$result"
    if ! jq -e '.status == "Accepted"' "$result" >/dev/null; then
        id="$(jq -er .id "$result")"
        xcrun notarytool log "$id" "${auth[@]}" | jq '.issues[]? | {severity,code,message}' >&2 || true
        exit 1
    fi
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
    codesign --verify --strict -R="$requirement" "$image"
    hdiutil verify "$image"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
done
shasum -a 256 "${images[@]}" > "$private/SHA256SUMS"
mv "$private/SHA256SUMS" SHA256SUMS
