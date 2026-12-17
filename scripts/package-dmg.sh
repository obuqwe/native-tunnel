#!/bin/bash
set -euo pipefail

if [[ $# -lt 2 ]]; then
    echo "Usage: $0 <path-to-Native.app> <output.dmg> [volume-name]" >&2
    exit 2
fi

APP_PATH="$1"
OUTPUT_DMG="$2"
VOLUME_NAME="${3:-Native}"

if [[ ! -d "$APP_PATH" ]]; then
    echo "App bundle not found: $APP_PATH" >&2
    exit 1
fi

OUTPUT_DIR="$(cd "$(dirname "$OUTPUT_DMG")" && pwd)"
OUTPUT_FILE="$OUTPUT_DIR/$(basename "$OUTPUT_DMG")"
APP_NAME="$(basename "$APP_PATH")"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/native-dmg.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

ditto "$APP_PATH" "$STAGING_DIR/$APP_NAME"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$OUTPUT_FILE"
/usr/bin/hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$OUTPUT_FILE" >/dev/null

echo "Created $OUTPUT_FILE"
