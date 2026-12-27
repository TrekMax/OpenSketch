#!/bin/bash
# Turn a trusted local release ZIP and its checksum into one portable .command.
set -euo pipefail
[[ $# == 1 && "$1" == *-local.zip ]] || { echo "Usage: $0 OpenSketch-*-local.zip" >&2; exit 2; }
archive="$1"
dir="$(cd "$(dirname "$archive")" && pwd)"
template="$(cd "$(dirname "$0")" && pwd)/install-replace.sh"
digest="$(shasum -a 256 < "$archive" | awk '{print $1}')"
[[ "$digest" == "$(awk 'NR==1 {print $1}' "$archive.sha256")" ]] || {
    echo "Archive checksum mismatch" >&2; exit 1;
}
tmp="$(mktemp "$dir/.installer.XXXXXXXX")"
trap 'rm -f "$tmp"' EXIT
sed "s/^payload_sha256=.*/payload_sha256=$digest/" "$template" >"$tmp"
printf '\n# OPENSKETCH_PAYLOAD\n' >>"$tmp"
/usr/bin/base64 -b 76 -i "$archive" >>"$tmp"
chmod 755 "$tmp"
mv -f "$tmp" "$dir/Install-OpenSketch.command"
