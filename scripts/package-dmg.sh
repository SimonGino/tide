#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${1:-${TIDE_VERSION:-0.3.0}}"
VERSION="${VERSION#v}"
ARCH="$(uname -m)"

"$ROOT_DIR/scripts/bundle-app.sh" release "$VERSION"

DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Tide.app"
DMG_NAME="Tide-v${VERSION}-${ARCH}.dmg"
ZIP_NAME="Tide-v${VERSION}-${ARCH}.zip"
DMG_PATH="$DIST_DIR/$DMG_NAME"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

STAGING_DIR="$(mktemp -d /tmp/tide-dmg-XXXXXX)"
trap 'rm -rf "$STAGING_DIR"' EXIT

cp -R "$APP_DIR" "$STAGING_DIR/Tide.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_PATH" "$ZIP_PATH" "$DIST_DIR/SHA256SUMS.txt"

hdiutil create \
  -volname "Tide" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

echo "Packaged:"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$DIST_DIR/SHA256SUMS.txt"
