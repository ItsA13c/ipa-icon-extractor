#!/usr/bin/env bash
set -euo pipefail

# Builds an unsigned device IPA for a generic iOS destination and copies it to
# dist/IPAIconExtractor-<version>.ipa. Intended for macOS with Xcode installed.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-${GITHUB_REF_NAME:-1.0.0}}"
VERSION="${VERSION#v}"
DERIVED_DATA="$ROOT/build/DerivedData"
DIST="$ROOT/dist"
APP_NAME="IPAIconExtractor"
SCHEME="IPAIconExtractor"
PROJECT="$ROOT/$APP_NAME.xcodeproj"

rm -rf "$DERIVED_DATA" "$DIST"
mkdir -p "$DIST/Payload"

xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build

APP_PATH="$DERIVED_DATA/Build/Products/Release-iphoneos/$APP_NAME.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "error: built app not found at $APP_PATH" >&2
  exit 1
fi

cp -R "$APP_PATH" "$DIST/Payload/"
IPA_PATH="$DIST/${APP_NAME}-${VERSION}.ipa"
(
  cd "$DIST"
  /usr/bin/zip -qry "$IPA_PATH" Payload
)

echo "Packaged $IPA_PATH"
/usr/bin/unzip -l "$IPA_PATH" | head -25
