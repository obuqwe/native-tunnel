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

let bounds = NSRect(x: 0, y: 0, width: logicalW, height: logicalH)

// Subtle macOS-style cool light gradient background
let bgGradient = NSGradient(
    starting: NSColor(calibratedRed: 0.955, green: 0.968, blue: 0.992, alpha: 1.0),
    ending: NSColor(calibratedRed: 0.992, green: 0.994, blue: 0.998, alpha: 1.0)
)
bgGradient?.draw(in: bounds, angle: 90)

// Soft radial glow behind the app icon (left) and Applications folder (right)
let centerY: CGFloat = 185 // flipped: Finder y=175 from top == 360-175=185 from bottom
let leftX: CGFloat = 155
let rightX: CGFloat = 405

func drawSoftPlate(center: NSPoint, radius: CGFloat, tint: NSColor) {
    let rect = NSRect(
        x: center.x - radius,
        y: center.y - radius,
        width: radius * 2,
        height: radius * 2
    )
    let path = NSBezierPath(roundedRect: rect, xRadius: 28, yRadius: 28)
    tint.withAlphaComponent(0.06).setFill()
    path.fill()
    tint.withAlphaComponent(0.14).setStroke()
    path.lineWidth = 1.25
    path.stroke()
}

drawSoftPlate(
    center: NSPoint(x: leftX, y: centerY),
    radius: 74,
    tint: NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.92, alpha: 1.0)
)
drawSoftPlate(
    center: NSPoint(x: rightX, y: centerY),
    radius: 74,
    tint: NSColor(calibratedRed: 0.25, green: 0.56, blue: 0.96, alpha: 1.0)
)

// Clean curved/straight drag-and-drop arrow from left (Native.app) to right (Applications)
let arrowY = centerY + 6
let startX: CGFloat = 248
let endX: CGFloat = 312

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
    if [[ -f "$MOUNT_POINT/.VolumeIcon.icns" ]]; then
        /usr/bin/SetFile -a C "$MOUNT_POINT" 2>/dev/null || true
    fi
    /usr/bin/SetFile -a V "$MOUNT_POINT/.background" 2>/dev/null || true

    # Configure Finder window bounds, icon positions, and background picture using
    # the exact POSIX mount point (works even if another volume named "Native" is mounted).
    /usr/bin/osascript - "$MOUNT_POINT" "$APP_NAME" <<'APPLESCRIPT' || true
on run argv
    set mountPath to item 1 of argv
    set appName to item 2 of argv
    set mountAlias to (POSIX file mountPath) as alias
    set bgAlias to (POSIX file (mountPath & "/.background/background.png")) as alias

    tell application "Finder"
        open mountAlias
        delay 0.5
        set win to container window of mountAlias
        set current view of win to icon view
        set toolbar visible of win to false
        set statusbar visible of win to false
        set bounds of win to {240, 160, 800, 520}
        set viewOptions to icon view options of win
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 13
        set background picture of viewOptions to bgAlias
        set position of item appName of win to {155, 175}
        set position of item "Applications" of win to {405, 175}
        try
            set position of item ".background" of win to {155, 520}
        end try
        try
            set position of item ".fseventsd" of win to {405, 520}
        end try
        close win
        open mountAlias
        update mountAlias without registering applications
        delay 1.5
        close container window of mountAlias
    end tell
end run
APPLESCRIPT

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
