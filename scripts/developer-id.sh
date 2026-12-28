#!/bin/bash
# Shared by the signing, notarization and mounted-app checks.
developer_id_requirement() {
    [[ "${APPLE_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ ]] || {
        echo "Invalid APPLE_TEAM_ID" >&2
        return 1
    }
    printf 'anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "%s"' "$APPLE_TEAM_ID"
}

# Preserve order and spaces in paths. Bash 3.2 with nounset needs the guard for an empty list.
set_signing_search_list() {
    security list-keychains -d user -s "$@" ${saved_keychains[@]+"${saved_keychains[@]}"}
}

cleanup_developer_id() {
    local failed=0
    if [[ -n "${signing_keychain:-}" ]]; then
        set_signing_search_list || { echo "Could not restore the keychain search list." >&2; failed=1; }
        security delete-keychain "$signing_keychain" || failed=1
    fi
    rm -rf "$signing_dir" || failed=1
    return "$failed"
}

# The caller invokes cleanup_developer_id from its EXIT trap, including on import failures.
import_developer_id() {
    local listing path keychain p12 password
    # create-keychain may itself change the search list, so snapshot it first.
    listing="$(security list-keychains -d user)"
    saved_keychains=()
    while read -r path; do
        [[ -n "$path" ]] || continue
        [[ "$path" == \"/*\" ]] || { echo "Unexpected keychain search list entry." >&2; return 1; }
        path="${path#\"}"
        saved_keychains+=("${path%\"}")
    done <<< "$listing"

    signing_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/opensketch-sign.XXXXXXXX")"
    keychain="$signing_dir/signing.keychain-db"
    p12="$signing_dir/signing.p12"
    password="$(openssl rand -hex 32)"
    (umask 077; printf '%s' "$MACOS_P12_BASE64" | base64 -D > "$p12")
    unset MACOS_P12_BASE64
    security create-keychain -p "$password" "$keychain"
    signing_keychain="$keychain"
    security set-keychain-settings -lut 1800 "$keychain"
    security unlock-keychain -p "$password" "$keychain"
    security import "$p12" -k "$keychain" -P "$MACOS_P12_PASSWORD" -T /usr/bin/codesign >/dev/null
    unset MACOS_P12_PASSWORD
    rm -f "$p12"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
    # codesign uses the user's search list for certificate chains even with --keychain.
    set_signing_search_list "$keychain"
    identity="$(security find-identity -v -p codesigning "$keychain" |
        awk -v team="($APPLE_TEAM_ID)\"" '/"Developer ID Application: / && index($0, team) {print $2}')"
    [[ "$identity" =~ ^[a-fA-F0-9]{40}$ ]] || {
        echo "Expected exactly one Developer ID Application identity for APPLE_TEAM_ID." >&2
        return 1
    }
    if ! security find-identity -v -p codesigning |
        awk -v wanted="$identity" '$2 == wanted { found = 1 } END { exit !found }'; then
        echo "Imported Developer ID Application identity is not visible in the user keychain search list." >&2
        return 1
    fi
}
