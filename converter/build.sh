#!/bin/bash
# Builds "BFME Converter.app" into out/. Needs only Apple's command line tools. GPL-3.0.
# SIGN_IDENTITY: a Developer ID, to give the app to others; without it the app is signed for this Mac only.
set -euo pipefail
cd "$(dirname "$0")/.."
app="out/BFME Converter.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/project"
xcrun swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 converter/*.swift -o "$app/Contents/MacOS/BFME Converter"
cp LICENSE "$app/Contents/Resources/"
for f in $(git ls-files bfmeport phone requirements.txt); do
  mkdir -p "$app/Contents/Resources/project/$(dirname "$f")"
  cp "$f" "$app/Contents/Resources/project/$f"
done
icons=$(mktemp -d)/icon.iconset
mkdir -p "$icons"
for s in 16 32 128 256 512; do
  sips -z $s $s phone/icon.png --out "$icons/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) phone/icon.png --out "$icons/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/icon.icns"
rm -rf "$(dirname "$icons")"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>BFME Converter</string>
<key>CFBundleIdentifier</key><string>org.bfmeport.converter</string>
<key>CFBundleName</key><string>BFME Converter</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --options runtime ${SIGN_IDENTITY:+--timestamp} --sign "${SIGN_IDENTITY:--}" "$app"
echo "$app"
