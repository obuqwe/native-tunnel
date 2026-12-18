import AppKit
import Foundation
import VPNCore

struct DiscoveredApp: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var bundleID: String?
    var bundlePath: String?
    var executablePath: String?
    var isRunning: Bool

    var iconLookupPath: String? {
        bundlePath ?? executablePath
    }
}

@MainActor
final class AppDiscovery: ObservableObject {
    static let shared = AppDiscovery()

    @Published private(set) var apps: [DiscoveredApp] = []
    @Published private(set) var isScanning = false

    private let iconCache = NSCache<NSString, NSImage>()
    private var scanEpoch: UInt64 = 0

    init() {
        iconCache.countLimit = 64
        iconCache.totalCostLimit = 1 * 1024 * 1024
    }

    func refresh(language: AppLanguage = .auto) async {
        scanEpoch &+= 1
        let epoch = scanEpoch
        isScanning = true

        let installedApps = await Task.detached(priority: .utility) {
            Self.scanInstalledApps()
        }.value

        guard epoch == scanEpoch, !Task.isCancelled else {
            if epoch == scanEpoch {
                isScanning = false
            }
            return
        }

        let runningApps = Self.runningApps(language: language)
        apps = Self.merge(installed: installedApps, running: runningApps)
        isScanning = false
    }

    func clear() {
        scanEpoch &+= 1
        isScanning = false
        apps.removeAll(keepingCapacity: false)
        removeAllCachedIcons()
    }

    func cachedIcon(forPath path: String?, bundleID: String?) -> NSImage? {
        let cacheKey: String
        if let path, !path.isEmpty {
            cacheKey = path
        } else if let bundleID, !bundleID.isEmpty {
            cacheKey = "bundle-id:\(bundleID)"
        } else {
            return nil
        }
        let key = cacheKey as NSString
        if let cached = iconCache.object(forKey: key) { return cached }

        return autoreleasepool {
            let sourcePath: String
            if let path, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                sourcePath = path
            } else if let bundleID,
                      let appURL = NSWorkspace.shared.urlForApplication(
                          withBundleIdentifier: bundleID
                      ) {
                sourcePath = appURL.resolvingSymlinksInPath().standardizedFileURL.path
            } else {
                return nil
            }

            let fullSizeIcon = NSWorkspace.shared.icon(forFile: sourcePath)
            guard let thumbnail = Self.makeThumbnail(from: fullSizeIcon, pixels: 32) else {
                return nil
            }
            iconCache.setObject(
                thumbnail,
                forKey: key,
                cost: 32 * 32 * 4
            )
            return thumbnail
        }
    }

    func removeAllCachedIcons() {
        iconCache.removeAllObjects()
    }

    private static func runningApps(language: AppLanguage) -> [DiscoveredApp] {
        NSWorkspace.shared.runningApplications.compactMap { running in
            let localizedName = running.localizedName?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedBundleURL = running.bundleURL?
                .resolvingSymlinksInPath()
                .standardizedFileURL
            let resolvedExecutableURL = running.executableURL?
                .resolvingSymlinksInPath()
                .standardizedFileURL

            let bundlePath: String?
            if let resolvedBundleURL,
               resolvedBundleURL.pathExtension.lowercased() == "app" {
                bundlePath = resolvedBundleURL.path
            } else {
                bundlePath = nil
            }
            let executablePath = resolvedExecutableURL?.path
            let bundleID = running.bundleIdentifier
            let name = nonEmpty(localizedName)
                ?? resolvedBundleURL?.deletingPathExtension().lastPathComponent
                ?? resolvedExecutableURL?.lastPathComponent
                ?? bundleID
                ?? L10n.t("discovery.process_fallback", language)

            guard bundlePath != nil || executablePath != nil || bundleID != nil else {
                return nil
            }

            let identity: String
            if let bundlePath {
                identity = "bundle:\(bundlePath.lowercased())"
            } else if let executablePath {
                identity = "exec:\(executablePath.lowercased())"
            } else {
                identity = "bundle-id:\((bundleID ?? name).lowercased())"
            }

            return DiscoveredApp(
                id: identity,
                name: name,
                bundleID: bundleID,
                bundlePath: bundlePath,
                executablePath: executablePath,
                isRunning: true
            )
        }
    }

    nonisolated private static func scanInstalledApps() -> [DiscoveredApp] {
        let fileManager = FileManager.default
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications", isDirectory: true),
        ]

        var seenPaths = Set<String>()
        var discovered: [DiscoveredApp] = []

        for root in roots {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                continue
            }

            let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isPackageKey, .isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            while let candidate = autoreleasepool(invoking: {
                enumerator?.nextObject() as? URL
            }) {
                guard candidate.pathExtension.lowercased() == "app" else { continue }

                autoreleasepool {
                    let resolved = candidate
                        .resolvingSymlinksInPath()
                        .standardizedFileURL
                    let normalizedPath = resolved.path.lowercased()
                    guard seenPaths.insert(normalizedPath).inserted else {
                        return
                    }

                    let infoURL = resolved
                        .appendingPathComponent("Contents", isDirectory: true)
                        .appendingPathComponent("Info.plist", isDirectory: false)
                    var info: [String: Any] = [:]
                    if let data = try? Data(contentsOf: infoURL),
                       let propertyList = try? PropertyListSerialization.propertyList(
                           from: data,
                           options: [],
                           format: nil
                       ),
                       let dictionary = propertyList as? [String: Any] {
                        info = dictionary
                    }

                    let displayName = nonEmpty(
                        info["CFBundleDisplayName"] as? String
                    )
                        ?? nonEmpty(info["CFBundleName"] as? String)
                        ?? resolved.deletingPathExtension().lastPathComponent
                    let executableName = nonEmpty(
                        info["CFBundleExecutable"] as? String
                    )
                    let executablePath = executableName.map {
                        resolved
                            .appendingPathComponent("Contents/MacOS", isDirectory: true)
                            .appendingPathComponent($0)
                            .path
                    }

                    discovered.append(
                        DiscoveredApp(
                            id: "bundle:\(normalizedPath)",
                            name: displayName,
                            bundleID: nonEmpty(
                                info["CFBundleIdentifier"] as? String
                            ),
                            bundlePath: resolved.path,
                            executablePath: executablePath,
                            isRunning: false
                        )
                    )
                }
            }
        }

        return discovered
    }

    private static func merge(
        installed: [DiscoveredApp],
        running: [DiscoveredApp]
    ) -> [DiscoveredApp] {
        var merged: [String: DiscoveredApp] = [:]

        for app in installed {
            merged[app.id] = app
        }

        for runningApp in running {
            var matchedID: String?
            if let bundlePath = runningApp.bundlePath {
                matchedID = "bundle:\(bundlePath.lowercased())"
            }

            if let matchedID, var existing = merged[matchedID] {
                existing.isRunning = true
                if existing.bundleID == nil {
                    existing.bundleID = runningApp.bundleID
                }
                if existing.executablePath == nil {
                    existing.executablePath = runningApp.executablePath
                }
                merged[matchedID] = existing
            } else {
                merged[runningApp.id] = runningApp
            }
        }

        return merged.values.sorted {
            if $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedSame {
                return ($0.bundlePath ?? $0.executablePath ?? "") <
                    ($1.bundlePath ?? $1.executablePath ?? "")
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func makeThumbnail(from source: NSImage, pixels: Int) -> NSImage? {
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
            return nil
        }

        let size = NSSize(width: pixels, height: pixels)
        representation.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        let thumbnail = NSImage(size: size)
        thumbnail.addRepresentation(representation)
        return thumbnail
    }

    nonisolated private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
