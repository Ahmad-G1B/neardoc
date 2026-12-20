#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/NearDoc.app"
DMG="$ROOT/dist/NearDoc-macOS.dmg"
ZIP="$ROOT/dist/NearDoc-macOS.zip"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/dist" "$ROOT/build/module-cache"

if [ -f "$ROOT/macos/Resources/Bridge.icns" ]; then
  cp "$ROOT/macos/Resources/Bridge.icns" "$APP/Contents/Resources/NearDoc.icns"
fi
if [ -f "$ROOT/macos/Resources/BridgeLogo.png" ]; then
  cp "$ROOT/macos/Resources/BridgeLogo.png" "$APP/Contents/Resources/NearDocLogo.png"
fi

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>NearDoc</string>
	<key>CFBundleExecutable</key>
	<string>NearDoc</string>
	<key>CFBundleIconFile</key>
	<string>NearDoc.icns</string>
	<key>CFBundleIdentifier</key>
	<string>com.shahnawaz.neardoc.mac</string>
	<key>CFBundleName</key>
	<string>NearDoc</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.2.0</string>
	<key>CFBundleVersion</key>
	<string>1.2.0</string>
	<key>CFBundleDocumentTypes</key>
	<array>
		<dict>
			<key>CFBundleTypeName</key>
			<string>Any File</string>
			<key>CFBundleTypeRole</key>
			<string>Viewer</string>
			<key>LSItemContentTypes</key>
			<array>
				<string>public.item</string>
			</array>
		</dict>
	</array>
	<key>LSMinimumSystemVersion</key>
	<string>12.3</string>
	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSAllowsLocalNetworking</key>
		<true/>
	</dict>
	<key>NSBonjourServices</key>
	<array>
		<string>_adb-tls-pairing._tcp</string>
		<string>_adb-tls-connect._tcp</string>
	</array>
	<key>NSLocalNetworkUsageDescription</key>
	<string>NearDoc connects directly to your Android phone on your local network.</string>
</dict>
</plist>
EOF

mkdir -p "$ROOT/build/module-cache/arm64" "$ROOT/build/module-cache/x86_64"
SOURCES=(
  "$ROOT/macos/Sources/ToolLocator.swift"
  "$ROOT/macos/Sources/PairingHost.swift"
  "$ROOT/macos/Sources/PhoneFilesPanel.swift"
  "$ROOT/macos/Sources/WirelessQrPairer.swift"
  "$ROOT/macos/Sources/main.swift"
)
FRAMEWORKS=(
  -framework AppKit -framework CoreImage -framework Network -framework CryptoKit
  -framework Security -framework UserNotifications -framework UniformTypeIdentifiers
)

echo "Compiling NearDoc.app (Universal: arm64 + x86_64)..."
swiftc -target arm64-apple-macos12.3 \
  -module-cache-path "$ROOT/build/module-cache/arm64" \
  -parse-as-library "${FRAMEWORKS[@]}" "${SOURCES[@]}" \
  -o "$ROOT/build/NearDoc-arm64"

swiftc -target x86_64-apple-macos14.0 \
  -module-cache-path "$ROOT/build/module-cache/x86_64" \
  -parse-as-library "${FRAMEWORKS[@]}" "${SOURCES[@]}" \
  -o "$ROOT/build/NearDoc-x86_64"

lipo -create "$ROOT/build/NearDoc-arm64" "$ROOT/build/NearDoc-x86_64" -output "$APP/Contents/MacOS/NearDoc"
rm -f "$ROOT/build/NearDoc-arm64" "$ROOT/build/NearDoc-x86_64"

SIGN_ID="${NEARDOC_CODESIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "NearDoc Local Dev"; then
    SIGN_ID="NearDoc Local Dev"
  else
    SIGN_ID="-"
  fi
fi
echo "Signing NearDoc.app with identity: $SIGN_ID"
codesign --force --deep --sign "$SIGN_ID" "$APP"

rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "Built: $APP"
echo "Packaged: $ZIP"

if hdiutil create -volname "NearDoc" -srcfolder "$APP" -ov -format UDZO "$DMG" 2>/dev/null; then
  echo "Packaged: $DMG"
fi
