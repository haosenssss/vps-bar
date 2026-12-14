#!/bin/bash
# Builds the app and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin=$(swift build -c release --show-bin-path)
# Not inside this folder: iCloud marks files on the Desktop, and marked apps cannot be signed.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/VPS Bar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/VPSBar" "$app/Contents/MacOS/"
cp -R Fonts Scripts/remote.sh Scripts/askpass.sh "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.vpsbar</string>
  <key>CFBundleName</key><string>VPS Bar</string>
  <key>CFBundleExecutable</key><string>VPSBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
# A fixed identity keeps the keychain from asking again after every build. Without one the app is signed ad hoc.
identity=$(security find-identity -v -p codesigning | awk '$2 ~ /^[0-9A-F]{40}$/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
target="/Applications/VPS Bar.app"
rm -rf "$target"
ditto "$app" "$target"
echo "Installed $target"
