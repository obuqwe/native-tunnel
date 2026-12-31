#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
DEV_BUILD="${DEV_BUILD:-0}"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
if [[ "$DEV_BUILD" == "1" ]]; then
    APP_NAME="Native Dev"
    BUNDLE_ID="com.nativevpn.app.dev"
else
    APP_NAME="Native"
    BUNDLE_ID="com.nativevpn.app"
fi
APP_DIR="$DIST_DIR/${APP_NAME}.app"
TARGET_ARCH="${TARGET_ARCH:-arm64}"

case "$TARGET_ARCH" in
    arm64|x86_64) ;;
    *)
        echo "TARGET_ARCH must be arm64 or x86_64 (got '$TARGET_ARCH')" >&2
        exit 2
        ;;
esac

cd "$ROOT_DIR"

swift build -c "$BUILD_CONFIG" --arch "$TARGET_ARCH" --product NativeVPNApp
swift build -c "$BUILD_CONFIG" --arch "$TARGET_ARCH" --product nativevpnd
swift build -c "$BUILD_CONFIG" --arch "$TARGET_ARCH" --product nativevpn-mcp
BIN_DIR="$(swift build -c "$BUILD_CONFIG" --arch "$TARGET_ARCH" --show-bin-path)"

if [[ ! -x "$BIN_DIR/NativeVPNApp" ]]; then
    echo "NativeVPNApp binary not found in $BIN_DIR" >&2
    exit 1
fi
if [[ ! -x "$BIN_DIR/nativevpnd" ]]; then
    echo "nativevpnd binary not found in $BIN_DIR" >&2
    exit 1
fi

if [[ "${ISOLATED_BUILD:-0}" == "1" ]]; then
    DIST_DIR="$(mktemp -d "$ROOT_DIR/.build/bundle.XXXXXX")"
    APP_DIR="$DIST_DIR/${APP_NAME}.app"
elif [[ "$APP_DIR" != "$ROOT_DIR/dist/Native.app" && "$APP_DIR" != "$ROOT_DIR/dist/Native Dev.app" ]]; then
    echo "Refusing to replace unexpected path: $APP_DIR" >&2
    exit 1
else
    rm -rf "$APP_DIR"
fi
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nativevpn-bundle.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
ICONSET_DIR="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

SWIFT_BIN="$(command -v swift)"
"$SWIFT_BIN" - "$ICONSET_DIR" "$DEV_BUILD" <<'SWIFT'
import AppKit
import Foundation

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let isDevBuild = CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "1"
let fileManager = FileManager.default
try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func drawIcon(pixels: Int, to url: URL) throws {
    guard let representation = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: representation) else {
        throw NSError(domain: "NativeVPNIcon", code: 1)
    }

    let size = CGFloat(pixels)
    representation.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high

    let inset = size * 0.055
    let backgroundRect = NSRect(
        x: inset,
        y: inset,
        width: size - inset * 2,
        height: size - inset * 2
    )
    let background = NSBezierPath(
        roundedRect: backgroundRect,
        xRadius: size * 0.22,
        yRadius: size * 0.22
    )
    let gradient = isDevBuild
        ? NSGradient(
            starting: NSColor(calibratedRed: 0.92, green: 0.45, blue: 0.08, alpha: 1),
            ending: NSColor(calibratedRed: 0.78, green: 0.22, blue: 0.14, alpha: 1)
        )
        : NSGradient(
            starting: NSColor(calibratedRed: 0.10, green: 0.35, blue: 0.88, alpha: 1),
            ending: NSColor(calibratedRed: 0.31, green: 0.18, blue: 0.72, alpha: 1)
        )
    gradient?.draw(in: background, angle: 90)

    NSColor.white.withAlphaComponent(0.22).setStroke()
    background.lineWidth = max(1, size * 0.018)
    background.stroke()

    let centerX = size * 0.5
    let shield = NSBezierPath()
    shield.move(to: NSPoint(x: centerX, y: size * 0.77))
    shield.curve(
        to: NSPoint(x: size * 0.745, y: size * 0.64),
        controlPoint1: NSPoint(x: size * 0.60, y: size * 0.755),
        controlPoint2: NSPoint(x: size * 0.705, y: size * 0.685)
    )
    shield.line(to: NSPoint(x: size * 0.745, y: size * 0.45))
    shield.curve(
        to: NSPoint(x: centerX, y: size * 0.22),
        controlPoint1: NSPoint(x: size * 0.705, y: size * 0.34),
        controlPoint2: NSPoint(x: size * 0.59, y: size * 0.265)
    )
    shield.curve(
        to: NSPoint(x: size * 0.255, y: size * 0.45),
        controlPoint1: NSPoint(x: size * 0.41, y: size * 0.265),
        controlPoint2: NSPoint(x: size * 0.295, y: size * 0.34)
    )
    shield.line(to: NSPoint(x: size * 0.255, y: size * 0.64))
    shield.curve(
        to: NSPoint(x: centerX, y: size * 0.77),
        controlPoint1: NSPoint(x: size * 0.295, y: size * 0.685),
        controlPoint2: NSPoint(x: size * 0.40, y: size * 0.755)
    )
    shield.close()
    NSColor.white.setFill()
    shield.fill()

    let check = NSBezierPath()
    check.lineWidth = max(1.2, size * 0.062)
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    check.move(to: NSPoint(x: size * 0.385, y: size * 0.50))
    check.line(to: NSPoint(x: size * 0.465, y: size * 0.415))
    check.line(to: NSPoint(x: size * 0.635, y: size * 0.60))
    NSColor(calibratedRed: 0.17, green: 0.32, blue: 0.78, alpha: 1).setStroke()
    check.stroke()

    guard let pngData = representation.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "NativeVPNIcon", code: 2)
    }
    try pngData.write(to: url, options: [.atomic])
}

let iconFiles: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (fileName, pixels) in iconFiles {
    try drawIcon(
        pixels: pixels,
        to: outputDirectory.appendingPathComponent(fileName)
    )
}
SWIFT

/usr/bin/iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"

APP_VERSION="${NATIVEVPN_APP_VERSION:-}"
if [[ -z "$APP_VERSION" && "${GITHUB_REF_NAME:-}" == v* ]]; then
    APP_VERSION="${GITHUB_REF_NAME#v}"
fi
if [[ -z "$APP_VERSION" ]]; then
    APP_VERSION="1.0.0"
fi

UPDATE_REPO="${NATIVEVPN_UPDATE_REPO:-${GITHUB_REPOSITORY:-}}"
if [[ -z "$UPDATE_REPO" ]]; then
    REMOTE_URL="$(git -C "$ROOT_DIR" remote get-url origin 2>/dev/null || true)"
    if [[ "$REMOTE_URL" =~ github\.com[:/]([A-Za-z0-9-]+/[A-Za-z0-9._-]+)(\.git)?$ ]]; then
        UPDATE_REPO="${BASH_REMATCH[1]%.git}"
    fi
fi

UPDATE_REPO_PLIST=""
if [[ -n "$UPDATE_REPO" ]]; then
    UPDATE_REPO_PLIST="    <key>NativeVPNUpdateRepository</key>
    <string>${UPDATE_REPO}</string>"
fi

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>NativeVPNApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}$( [[ "$DEV_BUILD" == "1" ]] && echo "-dev" )</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
${UPDATE_REPO_PLIST}
</dict>
</plist>
PLIST

install -m 0644 "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$APP_DIR/Contents/Resources/THIRD_PARTY_LICENSES.md"
install -m 0755 "$BIN_DIR/NativeVPNApp" "$APP_DIR/Contents/MacOS/NativeVPNApp"
install -m 0755 "$BIN_DIR/nativevpn-mcp" "$APP_DIR/Contents/MacOS/nativevpn-mcp"
install -m 0755 "$BIN_DIR/nativevpnd" "$APP_DIR/Contents/Resources/nativevpnd"

SING_BOX_SOURCE=""
for candidate in \
    "${SING_BOX_BIN:-}" \
    "$ROOT_DIR/build/sing-box-$TARGET_ARCH" \
    "$ROOT_DIR/build/sing-box"
do
    if [[ -n "$candidate" && -f "$candidate" && -x "$candidate" ]]; then
        SING_BOX_SOURCE="$candidate"
        break
    fi
done

if [[ -n "$SING_BOX_SOURCE" ]]; then
    install -m 0755 "$SING_BOX_SOURCE" "$APP_DIR/Contents/Resources/sing-box"
fi

for script_name in install-daemon.sh uninstall-daemon.sh; do
    if [[ -f "$ROOT_DIR/scripts/$script_name" ]]; then
        install -m 0755 "$ROOT_DIR/scripts/$script_name" "$APP_DIR/Contents/Resources/$script_name"
    fi
done

sign_code() {
    local target="$1"
    if [[ -f "$target" ]]; then
        /usr/bin/codesign --force --sign - "$target"
    fi
}

sign_code "$APP_DIR/Contents/MacOS/nativevpn-mcp"
sign_code "$APP_DIR/Contents/MacOS/NativeVPNApp"
sign_code "$APP_DIR/Contents/Resources/nativevpnd"
sign_code "$APP_DIR/Contents/Resources/sing-box"
sign_code "$APP_DIR/Contents/Resources/install-daemon.sh"
sign_code "$APP_DIR/Contents/Resources/uninstall-daemon.sh"
/usr/bin/codesign --force --sign - "$APP_DIR"

bash "$SCRIPT_DIR/verify-bundle.sh" "$APP_DIR" "$TARGET_ARCH"

echo "Built $APP_DIR"
