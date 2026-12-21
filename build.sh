#!/bin/bash
# ./build.sh       builds the app and installs it in /Applications
# ./build.sh zip   builds .build/VPS-Bar.zip for a release, for Apple and Intel Macs
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-install}
architectures=$(uname -m)
[ "$mode" != zip ] || architectures="arm64 x86_64"
binaries=()
for architecture in $architectures; do
  options=(-c release --triple "$architecture-apple-macosx14.0")
  swift build "${options[@]}"
  binaries+=("$(swift build "${options[@]}" --show-bin-path)/VPSBar")
done
# Not inside this folder: iCloud marks files on the Desktop, and marked apps cannot be signed.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/VPS Bar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/bin/lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/VPSBar"
# The symbols contain folder names of the Mac that built it.
/usr/bin/strip -S -x "$app/Contents/MacOS/VPSBar"
cp -R Fonts Icon/AppIcon.icns Scripts/remote.sh Scripts/askpass.sh "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.vpsbar</string>
  <key>CFBundleName</key><string>VPS Bar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>VPSBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
# A fixed identity keeps the keychain from asking again after every build. Without one the app is signed ad hoc.
# A release is ad hoc too, because a development certificate shows its owner's account name.
identity=
[ "$mode" = zip ] || identity=$(security find-identity -v -p codesigning | awk '$2 ~ /^[0-9A-F]{40}$/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
if [ "$mode" = zip ]; then
  ditto -c -k --norsrc --keepParent "$app" .build/VPS-Bar.zip
  echo "Built .build/VPS-Bar.zip"
  exit
fi
target="/Applications/VPS Bar.app"
rm -rf "$target"
ditto "$app" "$target"
echo "Installed $target"
