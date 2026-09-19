import Foundation

public struct SiteStore {
    public let url: URL
    private struct Document: Codable { var version: Int; var sites: [Site] }
    public init(url: URL) { self.url = url }
    public static var standard: SiteStore {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SiteStore(url: root.appendingPathComponent("FileManager/sites.json"))
    }
    public func load() throws -> [Site] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
        guard document.version == 1 else { throw StoreError.unsupportedVersion }
        guard Set(document.sites.map(\.id)).count == document.sites.count else { throw StoreError.duplicateID }
        return try document.sites.map { try $0.validated() }
    }
    public func save(_ sites: [Site]) throws {
        let validated = try sites.map { try $0.validated() }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Document(version: 1, sites: validated)).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public enum StoreError: LocalizedError {
        case unsupportedVersion, duplicateID
        public var errorDescription: String? {
            "站点配置格式不受支持或已损坏。原文件已保留，请检查配置后重试。"
        }
    }
}

public enum IdentityDiscovery {
    /// Metadata only: never opens candidate file contents. Arbitrary names remain user-selectable.
    public static func candidates(in directory: URL) throws -> [URL] {
        let entries = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return try entries.filter { url in
            let name = url.lastPathComponent
            guard !name.hasSuffix(".pub"), !name.hasSuffix("-cert"),
                  name.hasPrefix("id_") || name.hasSuffix(".pem") || name.hasSuffix(".key") else { return false }
            return try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
