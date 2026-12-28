#!/bin/bash
# Shared by the app builder and the release packager.
liquid_glass_sdk_major=26

macos_binary_arch() {
    local archs
    archs="$(lipo -archs "$1")" || return 1
    case "$archs" in
        arm64|x86_64) echo "$archs" ;;
        "arm64 x86_64"|"x86_64 arm64") echo universal2 ;;
        *) echo "Unsupported architectures: $archs" >&2; return 1 ;;
    esac
}

verify_macos_sdk() {
    local executable="$1" deployment="$2" expected_sdk="${3:-}" metadata
    metadata="$(xcrun vtool -show-build "$executable")" || return 1
    # vtool emits one load command per architecture. Reject missing fields too.
    if ! awk -v minimum="$liquid_glass_sdk_major" -v deployment="$deployment" -v expected="$expected_sdk" '
        $1 == "cmd"      { commands++; if ($2 != "LC_BUILD_VERSION") bad = 1 }
        $1 == "platform" { platforms++; if ($2 != "MACOS") bad = 1 }
        $1 == "minos"    { targets++; if ($2 != deployment) bad = 1 }
        $1 == "sdk" {
            sdks++
            if ($2 !~ /^[0-9]+[.][0-9]+([.][0-9]+)?$/ || int($2) < minimum ||
                (expected != "" && $2 != expected)) bad = 1
        }
        END { exit (bad || !commands || platforms != commands || targets != commands || sdks != commands) }
    ' <<< "$metadata"; then
        echo "Liquid Glass requires macOS SDK $liquid_glass_sdk_major+ (minOS $deployment${expected_sdk:+, selected SDK $expected_sdk}). Rebuild with scripts/build.sh." >&2
        echo "$metadata" >&2
        return 1
    fi
}
