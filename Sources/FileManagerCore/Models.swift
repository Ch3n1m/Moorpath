import Foundation

public struct Site: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var user: String
    public var port: Int?
    public var identity: String
    public var initialPath: String
    public var workspace: ServerWorkspace?
    public var readOnly: Bool?

    public init(id: UUID = UUID(), name: String = "", host: String = "", user: String = "",
                port: Int? = nil, identity: String = "", initialPath: String = ".") {
        self.id = id; self.name = name; self.host = host; self.user = user
        self.port = port; self.identity = identity; self.initialPath = initialPath
    }

    /// Navigation preferences must not invalidate task recovery identity.
    public func sameConnection(as other: Site?) -> Bool {
        guard let other else { return false }
        return id == other.id && host == other.host && user == other.user && port == other.port && identity == other.identity
    }

    public var displayName: String { name.isEmpty ? host : name }
    public var destination: String { user.isEmpty ? host : "\(user)@\(host)" }

    public func validated() throws -> Site {
        var s = self
        s.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        s.user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        s.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.host.contains("@") {
            let pieces = s.host.split(separator: "@", omittingEmptySubsequences: false)
            guard pieces.count == 2, s.user.isEmpty else { throw ValidationError.invalidAddress }
            s.user = String(pieces[0]); s.host = String(pieces[1])
        }
        if s.host.hasPrefix("["), s.host.hasSuffix("]") { s.host = String(s.host.dropFirst().dropLast()) }
        let hostCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:%")
        guard !s.host.isEmpty, !s.host.hasPrefix("-"), s.host.unicodeScalars.allSatisfy(hostCharacters.contains) else {
            throw ValidationError.invalidAddress
        }
        let userCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@\\")
        guard s.user.isEmpty || (!s.user.hasPrefix("-") && s.user.unicodeScalars.allSatisfy(userCharacters.contains)) else {
            throw ValidationError.invalidUser
        }
        if let port = s.port, !(1...65535).contains(port) { throw ValidationError.invalidPort }
        guard !s.identity.contains("\0"), !s.identity.contains("\n"), !s.identity.contains("\r") else {
            throw ValidationError.invalidIdentity
        }
        if !s.identity.isEmpty {
            s.identity = (s.identity as NSString).expandingTildeInPath
            guard s.identity.hasPrefix("/") else { throw ValidationError.invalidIdentity }
        }
        if s.initialPath.isEmpty { s.initialPath = "." }
        guard !s.initialPath.contains("\0") else { throw ValidationError.invalidPath }
        s.workspace = s.workspace?.sanitized()
        return s
    }
}

public enum ValidationError: LocalizedError {
    case invalidAddress, invalidUser, invalidPort, invalidIdentity, invalidPath
    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "请输入 IP、域名或 SSH 别名（端口请填在下方端口栏）。"
        case .invalidUser: return "用户名包含不支持的字符。"
        case .invalidPort: return "端口需在 1–65535 之间，或留空以使用 SSH 默认设置。"
        case .invalidIdentity: return "请选择有效的本地私钥文件路径。"
        case .invalidPath: return "远程路径包含无效字符。"
        }
    }
}

public struct RemoteEntry: Codable, Identifiable, Equatable, Sendable {
    public let name: String
    public let path: String
    public let size: Int64
    public let modified: Int64
    public let mode: String
    public let kind: String
    public let target: String?
    public var id: String { path }
    public var isDirectory: Bool { kind == "directory" }
    public var isLink: Bool { kind == "symlink" }
    public var kindLabel: String {
        switch kind {
        case "directory": return "目录"
        case "file": return "文件"
        case "symlink": return "符号链接"
        default: return "特殊文件"
        }
    }
    public var octalMode: String? {
        let chars = Array(mode)
        guard chars.count >= 9 else { return nil }
        let perms = Array(chars.suffix(9))
        var digits = ""
        for group in stride(from: 0, to: 9, by: 3) {
            var value = 0
            if perms[group] == "r" { value += 4 }
            else if perms[group] != "-" { return nil }
            if perms[group + 1] == "w" { value += 2 }
            else if perms[group + 1] != "-" { return nil }
            switch perms[group + 2] {
            case "x", "s", "t": value += 1
            case "-", "S", "T": break
            default: return nil
            }
            digits.append(String(value))
        }
        return digits
    }
    public var icon: String {
        if isDirectory { return "folder.fill" }
        if isLink { return "link" }
        return "doc"
    }
    public init(name: String, path: String, size: Int64, modified: Int64, mode: String, kind: String, target: String? = nil) {
        self.name = name; self.path = path; self.size = size; self.modified = modified; self.mode = mode; self.kind = kind; self.target = target
    }
}

public struct HelperRequest: Codable {
    public var id: String
    public var method: String
    public var site: Site?
    public var path: String?
    public var destination: String?
    public var policy: String?
    public var permissions: UInt32?
    public var target: String?
    public var recovery: String?
    public init(id: String = UUID().uuidString, method: String, site: Site? = nil, path: String? = nil) {
        self.id = id; self.method = method; self.site = site; self.path = path
    }
}

public struct HelperResponse: Decodable, Sendable {
    public let disk: DiskUsage?
    public let diskStatus: String?
    public let id: String
    public let ok: Bool
    public let path: String?
    public let entries: [RemoteEntry]?
    public let error: String?
    public let code: String?
    public let truncated: Bool?
    public let diagnostic: String?
    public let event: String?
    public let done: Int64?
    public let total: Int64?
    public let status: String?
    public let succeeded: Int?
    public let failed: Int?
    public let skipped: Int?
}

public enum RemotePath {
    public static func parent(of path: String) -> String {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return "/" }
        return "/" + parts.dropLast().joined(separator: "/")
    }

    public static func resolve(_ target: String, relativeTo directory: String) -> String {
        let raw = target.hasPrefix("/") ? target : (directory == "/" ? "/\(target)" : "\(directory)/\(target)")
        var stack: [Substring] = []
        for component in raw.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(component)
            }
        }
        return stack.isEmpty ? "/" : "/" + stack.joined(separator: "/")
    }
}
