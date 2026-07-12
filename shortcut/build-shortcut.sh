#!/usr/bin/env bash
# build-shortcut.sh - sign the shortcut source into an installable .shortcut.
#
# Apple's `shortcuts sign` reads a WFWorkflow property list (the source in
# gather-windows.shortcut.plist) and produces a signed, publicly shareable
# .shortcut that anyone can double-click to install (no "Allow Untrusted
# Shortcuts" toggle needed). Signing is done locally; it does not upload
# anything or require notarization.
#
# Two quirks worth knowing (both handled below):
#   - `shortcuts sign` only parses the input if the file has a `.shortcut`
#     extension, so we copy the source to a temp `*.shortcut` first.
#   - It prints harmless ObjC runtime warnings to stderr; ignore them if the
#     output file is produced.
#
# Usage:  ./build-shortcut.sh

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/gather-windows.shortcut.plist"
OUT="$DIR/Gather Windows.shortcut"

[[ -f "$SRC" ]] || {
	echo "Missing source plist: $SRC" >&2
	exit 1
}
command -v shortcuts >/dev/null || {
	echo "The 'shortcuts' CLI is missing (macOS 12+ required)." >&2
	exit 1
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp "$SRC" "$TMP/in.shortcut"

# --mode anyone => a signature anyone can install. `people-who-know-me` would
# restrict installation to your own contacts.
shortcuts sign --mode anyone --input "$TMP/in.shortcut" --output "$OUT" 2>/dev/null

[[ -s "$OUT" ]] || {
	echo "Signing failed: no output produced." >&2
	exit 1
}
echo "Signed: $OUT"
