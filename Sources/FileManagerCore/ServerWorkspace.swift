import Foundation

/// Local path metadata only; no remote file contents or automatic writes.
public struct ServerWorkspace: Codable, Equatable, Sendable {
    public var pinned: [String]
    public var recent: [String]
    public init(pinned: [String] = [], recent: [String] = []) {
        self.pinned = pinned; self.recent = recent
    }
    public static func valid(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0")
    }
    public func sanitized() -> Self {
        func unique(_ paths: [String], limit: Int) -> [String] {
            var seen = Set<String>()
            return Array(paths.filter { Self.valid($0) && seen.insert($0).inserted }.prefix(limit))
        }
        return Self(pinned: unique(pinned, limit: 20), recent: unique(recent, limit: 10))
    }
    public mutating func visit(_ path: String) {
        guard Self.valid(path) else { return }
        recent.removeAll { $0 == path }; recent.insert(path, at: 0)
        self = sanitized()
    }
}

public enum ServerSafety {
    // Fail closed for future operation methods in a read-only session.
    public static func allows(_ method: String, readOnly: Bool) -> Bool {
        !readOnly || ["list", "download", "ping", "cancel", "disconnect"].contains(method)
    }
    public static func sensitive(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        return parts.contains(".ssh") || name == ".env" || name.hasPrefix(".env.") ||
            name.hasSuffix(".key") || name.hasSuffix(".pem") ||
            ["id_rsa", "id_ed25519", "id_ecdsa", "credentials", "credentials.json", "shadow", "gshadow"].contains(name)
    }
    public static func context(for path: String) -> String? {
        func under(_ root: String) -> Bool { path == root || path.hasPrefix(root + "/") }
        if under("/etc") { return "系统配置 · 修改前请保留备份" }
        if under("/var/log") { return "服务器日志 · 可下载检查；删除可能影响运行中的服务" }
        if under("/var/www") || under("/srv") { return "网站与服务文件 · 上传前核对同名处理方式" }
        return nil
    }
}
