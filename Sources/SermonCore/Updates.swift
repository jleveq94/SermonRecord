import Foundation

/// A version such as 1.10.0, compared by its numbers, so that 1.10 is newer than 1.9.
public struct AppVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    private let parts: [Int]
    public let description: String

    /// Reads "1.10.0" and tags such as "v1.10.0". Anything after a dash is left out.
    public init?(_ text: String) {
        let number = text.drop { $0 == "v" || $0 == "V" }.prefix { $0 != "-" }
        let parts = number.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        self.parts = parts.map { $0! } + (parts.count == 2 ? [0] : [])
        description = String(number)
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { a.parts == b.parts }
    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// A published version of SermonRecord that can be downloaded.
public struct AppUpdate: Equatable, Sendable {
    public var version: AppVersion
    /// What is in it, such as "Sound controls and headphones". Can be empty.
    public var title: String
    public var diskImage: URL
    /// The release notes.
    public var page: URL

    public init(version: AppVersion, title: String, diskImage: URL, page: URL) {
        self.version = version; self.title = title; self.diskImage = diskImage; self.page = page
    }

    private static let project = "https://github.com/jleveq94/SermonRecord/releases/"
    /// The newest versions, for `newest(in:)`.
    public static let list = URL(string: "https://api.github.com/repos/jleveq94/SermonRecord/releases?per_page=10")!
    /// Always leads to the newest disk image, for when the list can't be read.
    public static let latestDiskImage = URL(string: project + "latest/download/SermonRecord.dmg")!
    public static let latestPage = URL(string: project + "latest")!

    private struct Release: Decodable {
        struct Asset: Decodable { var name: String; var state: String?; var browser_download_url: String }
        var tag_name: String
        var name: String?
        var html_url: String
        var draft: Bool
        var prerelease: Bool
        var assets: [Asset]
    }

    /// Reads GitHub's list of releases. A release has no files until its build is done, and is left out until then.
    public static func newest(in data: Data) throws -> AppUpdate? {
        try JSONDecoder().decode([Release].self, from: data).compactMap { release -> AppUpdate? in
            guard !release.draft, !release.prerelease, let version = AppVersion(release.tag_name),
                  let file = release.assets.first(where: { $0.name == "SermonRecord.dmg" && ($0.state ?? "uploaded") == "uploaded" }),
                  // Only ever opens files and pages of this project.
                  file.browser_download_url.hasPrefix(project + "download/"), release.html_url.hasPrefix(project),
                  let diskImage = URL(string: file.browser_download_url), let page = URL(string: release.html_url) else { return nil }
            var title = release.name ?? ""
            if title.hasPrefix(release.tag_name) { title = title.dropFirst(release.tag_name.count).trimmingCharacters(in: CharacterSet(charactersIn: ": ")) }
            return AppUpdate(version: version, title: title, diskImage: diskImage, page: page)
        }.max { $0.version < $1.version }
    }
}
