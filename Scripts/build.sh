#!/bin/bash
# Local builds use ad-hoc signing; set SIGN_IDENTITY for a Developer ID build.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${OUTPUT_DIR:-$PWD/.build}"
identifier="${BUNDLE_ID:-org.launchpadreplica.app}"
minimum="${MIN_MACOS:-27.3}"
version="${APP_VERSION:-0.1.0}"
build="${BUILD_NUMBER:-1}"
[[ "$identifier" =~ ^[A-Za-z0-9]+([.-][A-Za-z0-9]+)+$ && "$minimum" =~ ^[0-9][0-9]\.[0-9]+$ &&
   "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]] ||
   { echo "Invalid bundle identifier, version, or target." >&2; exit 2; }
mkdir -p "$out"; out=$(cd "$out" && pwd)
target="$out/Launchpad Replica.app"
[[ ! -e "$target" && ! -L "$target" ]] || { echo "Output already exists: $target" >&2; exit 2; }
scratch=$(mktemp -d "$out/.launchpad-build.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
candidate="$scratch/Launchpad Replica.app"
mkdir -p "$candidate/Contents/MacOS" "$candidate/Contents/Resources"
arches=()
for arch in ${ARCHS:-$(uname -m)}; do
    [[ "$arch" = arm64 || "$arch" = x86_64 ]] || { echo "Unsupported architecture: $arch" >&2; exit 2; }
    xcrun --sdk macosx swiftc -target "$arch-apple-macos$minimum" -O -warnings-as-errors Sources/*.swift -lsqlite3 -o "$scratch/LaunchpadReplica-$arch"
    arches+=("$scratch/LaunchpadReplica-$arch")
done
if [ "${#arches[@]}" -eq 1 ]; then cp "${arches[0]}" "$candidate/Contents/MacOS/LaunchpadReplica"
else /usr/bin/lipo -create "${arches[@]}" -output "$candidate/Contents/MacOS/LaunchpadReplica"; fi
cp Resources/Launchpad.icns "$candidate/Contents/Resources/Launchpad.icns"
cp -R Resources/zh-Hans.lproj "$candidate/Contents/Resources/"
cat > "$candidate/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Launchpad Replica</string>
<key>CFBundleDisplayName</key><string>Launchpad Replica</string>
<key>CFBundleExecutable</key><string>LaunchpadReplica</string>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$build</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleIconFile</key><string>Launchpad.icns</string>
<key>LSMinimumSystemVersion</key><string>$minimum</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSRemovableVolumesUsageDescription</key><string>List apps in a removable-volume folder only after you select that folder. 仅在你主动选择外置磁盘中的应用文件夹时读取其中的应用。</string>
<key>NSNetworkVolumesUsageDescription</key><string>List apps in a network-volume folder only after you select that folder.</string>
</dict></plist>
PLIST
/usr/bin/plutil -lint "$candidate/Contents/Info.plist" >/dev/null
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    /usr/bin/codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$candidate"
    if ! /usr/bin/codesign -d --verbose=4 "$candidate" 2>&1 | grep -q '^Authority=Developer ID Application:'; then
        echo "For external distribution, SIGN_IDENTITY must be an Apple Developer ID Application certificate." >&2; exit 3
    fi
    echo "Developer ID build only. Not yet notarized; do not distribute it as a trusted download."
else
    /usr/bin/codesign --force --sign - "$candidate"
    echo "Ad-hoc local build. Not a signed/notarized public download."
fi
/usr/bin/codesign --verify --strict "$candidate"
mv "$candidate" "$target"
printf '%s\n' "$target"
