import Foundation

public struct AppUpdateInfo: Equatable, Sendable {
    public let version: String
    public let tagName: String
    public let releaseURL: URL
    public let downloadURL: URL?
    public let zipDownloadURL: URL?
    public let zipAssetName: String?
    public let checksumsURL: URL?
    public let notes: String?

    public init(
        version: String,
        tagName: String,
        releaseURL: URL,
        downloadURL: URL?,
        zipDownloadURL: URL? = nil,
        zipAssetName: String? = nil,
        checksumsURL: URL? = nil,
        notes: String?
    ) {
        self.version = version
        self.tagName = tagName
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.zipDownloadURL = zipDownloadURL
        self.zipAssetName = zipAssetName
        self.checksumsURL = checksumsURL
        self.notes = notes
    }
}

enum UpdateCheckerError: Error, Equatable, Sendable {
    case invalidRepository
    case invalidResponse
    case httpStatus(Int)
}

enum UpdateChecker {
    private struct GitHubRelease: Decodable, Sendable {
        struct Asset: Decodable, Sendable {
            let name: String
            let browserDownloadURL: String

            private enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let htmlURL: String
        let body: String?
        let assets: [Asset]?

        private enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case assets
        }
    }

    static var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "1.0.0"
    }

    static var bundledRepository: String? {
        guard let raw = Bundle.main.infoDictionary?["NativeVPNUpdateRepository"] as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidRepository(trimmed) ? trimmed : nil
    }

    static func resolvedRepository(fallback: String? = nil) -> String? {
        if let bundled = bundledRepository {
            return bundled
        }
        if let fallback {
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidRepository(trimmed) {
                return trimmed
            }
        }
        return nil
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let candidateParts = numericVersionParts(candidate)
        let currentParts = numericVersionParts(current)
        let count = max(candidateParts.count, currentParts.count)

        for index in 0..<count {
            let lhs = index < candidateParts.count ? candidateParts[index] : 0
            let rhs = index < currentParts.count ? currentParts[index] : 0
            if lhs != rhs {
                return lhs > rhs
            }
        }
        return false
    }

    static func isValidRepository(_ repository: String) -> Bool {
        guard !repository.isEmpty,
              !repository.contains(where: \.isWhitespace) else {
            return false
        }

        let components = repository.split(
            separator: "/",
            omittingEmptySubsequences: false
        )
        guard components.count == 2 else { return false }

        let owner = String(components[0])
        let repo = String(components[1])
        guard !owner.isEmpty, !repo.isEmpty,
              owner != ".", owner != "..",
              repo != ".", repo != ".." else {
            return false
        }

        let ownerValid = owner.unicodeScalars.allSatisfy { scalar in
            isASCIIAlphaNumeric(scalar) || scalar.value == 45 // -
        }
        let repoValid = repo.unicodeScalars.allSatisfy { scalar in
            isASCIIAlphaNumeric(scalar)
                || scalar.value == 45 // -
                || scalar.value == 46 // .
                || scalar.value == 95 // _
        }
        return ownerValid && repoValid
    }

    static func checkLatestRelease(repository: String) async throws -> AppUpdateInfo? {
        guard isValidRepository(repository),
              let endpoint = URL(
                  string: "https://api.github.com/repos/\(repository)/releases/latest"
              ) else {
            throw UpdateCheckerError.invalidRepository
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(
            "NativeVPN/\(currentAppVersion)",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateCheckerError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw UpdateCheckerError.httpStatus(httpResponse.statusCode)
        }

        let release: GitHubRelease
        do {
            release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            throw UpdateCheckerError.invalidResponse
        }

        let tagName = release.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tagName.isEmpty,
              let releaseURL = URL(string: release.htmlURL),
              releaseURL.scheme != nil else {
            throw UpdateCheckerError.invalidResponse
        }

        guard isNewerVersion(tagName, than: currentAppVersion) else {
            return nil
        }

        let assets = release.assets ?? []
        let dmgAsset = selectAsset(from: assets, suffix: ".dmg")
        let zipAsset = selectAsset(from: assets, suffix: ".zip")
        let checksumsAsset = assets.first {
            $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame
        }

        let downloadURL = (dmgAsset ?? zipAsset)
            .flatMap { URL(string: $0.browserDownloadURL) }
        let zipDownloadURL = zipAsset
            .flatMap { URL(string: $0.browserDownloadURL) }
        let checksumsURL = checksumsAsset
            .flatMap { URL(string: $0.browserDownloadURL) }

        return AppUpdateInfo(
            version: normalizedVersion(tagName),
            tagName: tagName,
            releaseURL: releaseURL,
            downloadURL: downloadURL,
            zipDownloadURL: zipDownloadURL,
            zipAssetName: zipAsset?.name,
            checksumsURL: checksumsURL,
            notes: release.body
        )
    }

    private static var currentArchTokens: [String] {
        #if arch(arm64)
        return ["arm64", "aarch64"]
        #elseif arch(x86_64)
        return ["x86_64", "amd64", "intel"]
        #else
        return []
        #endif
    }

    private static func selectAsset(
        from assets: [GitHubRelease.Asset],
        suffix: String
    ) -> GitHubRelease.Asset? {
        let packages = assets.filter { asset in
            asset.name.lowercased().hasSuffix(suffix)
        }
        guard !packages.isEmpty else { return nil }

        let tokens = currentArchTokens
        if let exact = packages.first(where: { asset in
            let lower = asset.name.lowercased()
            return tokens.contains(where: { lower.contains($0) })
        }) {
            return exact
        }

        if let universal = packages.first(where: {
            $0.name.lowercased().contains("universal")
        }) {
            return universal
        }

        return packages[0]
    }

    private static func numericVersionParts(_ version: String) -> [Int] {
        var cleaned = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        return cleaned
            .split(separator: ".", omittingEmptySubsequences: false)
            .map { component in
                let digits = component.prefix(while: { character in
                    character >= "0" && character <= "9"
                })
                return Int(digits) ?? 0
            }
    }

    private static func normalizedVersion(_ tagName: String) -> String {
        var version = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.hasPrefix("v") || version.hasPrefix("V") {
            version.removeFirst()
        }
        return version
    }

    private static func isASCIIAlphaNumeric(_ scalar: UnicodeScalar) -> Bool {
        (48...57).contains(scalar.value)
            || (65...90).contains(scalar.value)
            || (97...122).contains(scalar.value)
    }
}
