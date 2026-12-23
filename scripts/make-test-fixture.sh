#!/usr/bin/env bash
set -euo pipefail

# Builds IPAIconExtractorTests/Fixtures/TestFixture.ipa on macOS.
# The catalog is compiled by actool so tests exercise the same Assets.car path
# as a real IPA.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$ROOT/IPAIconExtractorTests/Fixtures"
OUTPUT="$SOURCE_DIR/TestFixture.ipa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ipa-icon-fixture.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

APP="$WORK/Payload/TestApp.app"
CATALOG_OUT="$WORK/actool"
mkdir -p "$APP" "$CATALOG_OUT"

xcrun actool "$SOURCE_DIR/TestAssets.xcassets" \
  --compile "$CATALOG_OUT" \
  --platform iphoneos \
  --minimum-deployment-target 16.0 \
  --app-icon TestAppIcon \
  --include-all-app-icons \
  --output-partial-info-plist "$WORK/partial-info.plist" \
  --output-format human-readable-text

if [[ ! -f "$CATALOG_OUT/Assets.car" ]]; then
  echo "error: actool did not produce Assets.car" >&2
  find "$WORK" -maxdepth 3 -type f -print >&2
  exit 1
fi

cp "$CATALOG_OUT/Assets.car" "$APP/Assets.car"
cp "$SOURCE_DIR/Loose/TestAppIcon60x60@2x.png" "$APP/TestAppIcon60x60@2x.png"
cp "$SOURCE_DIR/Loose/TestAppIcon60x60@3x.png" "$APP/TestAppIcon60x60@3x.png"
cp "$SOURCE_DIR/Loose/iTunesArtwork" "$WORK/iTunesArtwork"

cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>Test App</string>
	<key>CFBundleExecutable</key>
	<string>TestApp</string>
	<key>CFBundleIdentifier</key>
	<string>com.example.ipaiconextractor.fixture</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>TestApp</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>CFBundleIcons</key>
	<dict>
		<key>CFBundlePrimaryIcon</key>
		<dict>
			<key>CFBundleIconFiles</key>
			<array>
				<string>TestAppIcon60x60</string>
			</array>
			<key>CFBundleIconName</key>
			<string>TestAppIcon</string>
		</dict>
		<key>CFBundleAlternateIcons</key>
		<dict>
			<key>TestAltIcon</key>
			<dict>
				<key>CFBundleIconName</key>
				<string>TestAltIcon</string>
			</dict>
		</dict>
	</dict>
</dict>
</plist>
PLIST

rm -f "$OUTPUT"
(
  cd "$WORK"
  /usr/bin/zip -qry "$OUTPUT" Payload iTunesArtwork
)

echo "Built $OUTPUT"
/usr/bin/unzip -l "$OUTPUT"
