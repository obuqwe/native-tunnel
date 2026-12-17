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

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/native-dmg.XXXXXX")"
STAGING_DIR="$WORK_DIR/staging"
RW_DMG="$WORK_DIR/rw.dmg"
MOUNT_POINT=""

cleanup() {
    if [[ -n "$MOUNT_POINT" && -d "$MOUNT_POINT" ]]; then
        /usr/bin/hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null \
            || /usr/bin/hdiutil detach "$MOUNT_POINT" -force -quiet 2>/dev/null \
            || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$STAGING_DIR/.background"
ditto "$APP_PATH" "$STAGING_DIR/$APP_NAME"
ln -s /Applications "$STAGING_DIR/Applications"

# Generate a clean 560x360 Retina (@2x = 1120x720) background image with a
# universal left-to-right drag arrow and subtle drop zones.
SWIFT_BIN="$(command -v swift)"
"$SWIFT_BIN" - "$STAGING_DIR/.background/background.png" <<'SWIFT'
import AppKit
import Foundation

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let logicalW: CGFloat = 560
let logicalH: CGFloat = 360
let scale: CGFloat = 2
let pixelW = Int(logicalW * scale)
let pixelH = Int(logicalH * scale)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pixelW,
    pixelsHigh: pixelH,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create DMG background bitmap\n", stderr)
    exit(1)
}

// Logical size sets 144 DPI (2x Retina) in PNG pHYs chunk so Finder maps
// it 1:1 to a 560x360 window.
rep.size = NSSize(width: logicalW, height: logicalH)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx
ctx.shouldAntialias = true
ctx.imageInterpolation = .high
ctx.cgContext.scaleBy(x: scale, y: scale)

let bounds = NSRect(x: 0, y: 0, width: logicalW, height: logicalH)

// Subtle macOS-style cool light gradient background
let bgGradient = NSGradient(
    starting: NSColor(calibratedRed: 0.955, green: 0.968, blue: 0.992, alpha: 1.0),
    ending: NSColor(calibratedRed: 0.992, green: 0.994, blue: 0.998, alpha: 1.0)
)
bgGradient?.draw(in: bounds, angle: 90)

// Finder anchors the background image at top-left (0, 0) of the content area.
// Icons are placed at (155, 170) and (405, 170) from top -> y = 360 - 170 = 190 from bottom.
let centerY: CGFloat = 190
let leftX: CGFloat = 155
let rightX: CGFloat = 405

func drawSoftPlate(center: NSPoint, width: CGFloat, height: CGFloat, yOffset: CGFloat, tint: NSColor) {
    let rect = NSRect(
        x: center.x - width / 2,
        y: center.y - height / 2 + yOffset,
        width: width,
        height: height
    )
    let path = NSBezierPath(roundedRect: rect, xRadius: 30, yRadius: 30)
    tint.withAlphaComponent(0.06).setFill()
    path.fill()
    tint.withAlphaComponent(0.15).setStroke()
    path.lineWidth = 1.25
    path.stroke()
}

drawSoftPlate(
    center: NSPoint(x: leftX, y: centerY),
    width: 168,
    height: 184,
    yOffset: -14,
    tint: NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.92, alpha: 1.0)
)
drawSoftPlate(
    center: NSPoint(x: rightX, y: centerY),
    width: 168,
    height: 184,
    yOffset: -14,
    tint: NSColor(calibratedRed: 0.25, green: 0.56, blue: 0.96, alpha: 1.0)
)

// Clean drag-and-drop arrow from left (Native.app) to right (Applications)
let arrowY = centerY
let startX: CGFloat = 254
let endX: CGFloat = 306

let shaft = NSBezierPath()
shaft.move(to: NSPoint(x: startX, y: arrowY))
shaft.line(to: NSPoint(x: endX - 6, y: arrowY))
shaft.lineWidth = 4.0
shaft.lineCapStyle = .round
NSColor(calibratedRed: 0.24, green: 0.44, blue: 0.86, alpha: 0.65).setStroke()
shaft.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: endX - 18, y: arrowY + 12))
head.line(to: NSPoint(x: endX, y: arrowY))
head.line(to: NSPoint(x: endX - 18, y: arrowY - 12))
head.lineWidth = 4.0
head.lineCapStyle = .round
head.lineJoinStyle = .round
NSColor(calibratedRed: 0.24, green: 0.44, blue: 0.86, alpha: 0.85).setStroke()
head.stroke()

// Subtle top wordmark
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
    .foregroundColor: NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.28, alpha: 0.72),
]
let title = NSAttributedString(string: "Native", attributes: titleAttrs)
let titleSize = title.size()
title.draw(at: NSPoint(x: (logicalW - titleSize.width) / 2, y: logicalH - 42))

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode DMG background PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outputURL)
SWIFT

# Copy custom volume icon from the app bundle so the mounted disk looks polished
if [[ -f "$APP_PATH/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP_PATH/Contents/Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
fi

# Create a read-write HFS+ DMG so Finder can persist .DS_Store layout
/usr/bin/hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -fs HFS+ \
    -format UDRW \
    -ov \
    "$RW_DMG" >/dev/null

# Attach the read-write image
ATTACH_OUTPUT="$(/usr/bin/hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_POINT="$(echo "$ATTACH_OUTPUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -n "$MOUNT_POINT" && -d "$MOUNT_POINT" ]]; then
    # Configure Finder window bounds, icon positions, and background picture.
    /usr/bin/osascript - "$VOLUME_NAME" "$APP_NAME" <<'APPLESCRIPT' || true
on run argv
    set volName to item 1 of argv
    set appName to item 2 of argv
    tell application "Finder"
        tell disk volName
            open
            delay 0.5
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set bounds of container window to {240, 160, 800, 520}
            set viewOptions to icon view options of container window
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to 104
            set text size of viewOptions to 13
            set background picture of viewOptions to file ".background:background.png"
            set position of item appName of container window to {155, 170}
            set position of item "Applications" of container window to {405, 170}
            update without registering applications
            delay 2
            close
        end tell
    end tell
end run
APPLESCRIPT

    sleep 1
    # Lock .DS_Store before detaching so Finder cannot overwrite icvp/background on unmount.
    if [[ -f "$MOUNT_POINT/.DS_Store" ]]; then
        chmod 444 "$MOUNT_POINT/.DS_Store" 2>/dev/null || true
        /usr/bin/chflags uchg "$MOUNT_POINT/.DS_Store" 2>/dev/null || true
    fi
    sync
    /usr/bin/hdiutil detach "$MOUNT_POINT" -quiet
    MOUNT_POINT=""
fi

rm -f "$OUTPUT_FILE"
/usr/bin/hdiutil convert "$RW_DMG" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -o "$OUTPUT_FILE" >/dev/null

echo "Created $OUTPUT_FILE"
