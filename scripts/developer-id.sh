#!/bin/bash
# Shared by the signing, notarization and mounted-app checks.
developer_id_requirement() {
    [[ "${APPLE_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ ]] || {
        echo "Invalid APPLE_TEAM_ID" >&2
        return 1
    }
    printf 'anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "%s"' "$APPLE_TEAM_ID"
}

# The caller owns the private directory and deletes the keychain in its EXIT trap.
import_developer_id() {
    local keychain="$1" p12="$2" password
    password="$(openssl rand -hex 32)"
    printf '%s' "$MACOS_P12_BASE64" | base64 -D > "$p12"
    unset MACOS_P12_BASE64
    security create-keychain -p "$password" "$keychain"
    security set-keychain-settings -lut 1800 "$keychain"
    security unlock-keychain -p "$password" "$keychain"
    security import "$p12" -k "$keychain" -P "$MACOS_P12_PASSWORD" -T /usr/bin/codesign >/dev/null
    unset MACOS_P12_PASSWORD
    rm -f "$p12"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
    identity="$(security find-identity -v -p codesigning "$keychain" |
        awk -v team="($APPLE_TEAM_ID)\"" '/"Developer ID Application: / && index($0, team) {print $2}')"
    [[ "$identity" =~ ^[a-fA-F0-9]{40}$ ]] || {
        echo "Expected exactly one Developer ID Application identity for APPLE_TEAM_ID." >&2
        exit 1
    }
}
