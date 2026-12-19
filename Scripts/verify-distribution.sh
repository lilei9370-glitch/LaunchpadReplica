#!/bin/bash
# Read-only gate for a notarized distribution build; does not submit anything.
set -euo pipefail
[[ $# -eq 1 && -d "$1" && "$1" = *.app ]] || { echo "Usage: $0 /path/to/Launchpad Replica.app" >&2; exit 2; }
app="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/codesign -d --verbose=4 "$app" 2>&1 | grep '^Authority=Developer ID Application:'
/usr/bin/xcrun stapler validate "$app"
/usr/bin/syspolicy_check distribution "$app"
echo "Passed distribution checks on this Mac."
