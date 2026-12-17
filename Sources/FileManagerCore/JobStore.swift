import Foundation
import Darwin

public enum StagingKind: Equatable, Sendable {
    case none
    case local
    case remote
}

public enum JobState: String, Codable, Equatable, Sendable {
    case queued, running, cancelling, completed, failed, cancelled, uncertain

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = JobState(rawValue: raw) ?? .uncertain
    }

    public var isActive: Bool { self == .running || self == .cancelling }
    public var isPending: Bool { self == .queued || isActive }
    public var canRetry: Bool { self == .failed || self == .cancelled || self == .uncertain }

    public var label: String {
        switch self {
        case .queued: return "等待中"
        case .running: return "执行中"
        case .cancelling: return "正在取消"
        case .completed: return "完成"
        case .failed: return "部分失败"
        case .cancelled: return "已取消"
        case .uncertain: return "需核对结果"
        }
    }
}

public struct FileJob: Codable, Identifiable {
    public var id: String { request.id }
    public var request: HelperRequest
    public var siteID: UUID?
    public var title: String
    public var state: JobState
    public var detail: String
    public var done: Int64
    public var total: Int64
    public var results: [String] = []
    public var reportURL: URL?
    public var canRetry: Bool { state.canRetry }
    public var stateLabel: String { state.label }
    public init(request: HelperRequest, siteID: UUID?, title: String, state: JobState = .queued, detail: String = "等待执行", done: Int64 = 0, total: Int64 = 0) {
        self.request=request; self.siteID=siteID; self.title=title; self.state=state; self.detail=detail; self.done=done; self.total=total
    }
}

/// Separate from site configuration. Never stores passwords, key contents, or authentication prompts.
public struct JobStore {
    public let directory: URL
    public init(directory: URL) { self.directory=directory }
    public static var standard: JobStore { JobStore(directory:SiteStore.standard.url.deletingLastPathComponent().appendingPathComponent("Tasks")) }
    private struct Document: Codable { let version: Int; let jobs: [FileJob] }
    public var url: URL { directory.appendingPathComponent("jobs.json") }
    public func folder(for id: String) throws -> URL {
        guard UUID(uuidString:id) != nil else { throw SiteStore.StoreError.duplicateID }
        return directory.appendingPathComponent(id)
    }
    public func load() throws -> [FileJob] {
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        let data=try Data(contentsOf:url)
        guard data.count <= 32*1024*1024 else { throw SiteStore.StoreError.unsupportedVersion }
        let document=try JSONDecoder().decode(Document.self,from:data)
        guard document.version == 1, Set(document.jobs.map(\.id)).count == document.jobs.count else { throw SiteStore.StoreError.unsupportedVersion }
        return try document.jobs.map { original in
            var job=original
            let folder=try folder(for:job.id)
            // Recompute local artifacts; never trust serialized arbitrary paths for cleanup/export.
            job.reportURL=folder.appendingPathComponent("任务报告.txt")
            job.request.recovery=folder.appendingPathComponent("Staging").path
            if job.state.isActive {
                job.state = .uncertain; job.detail = "上次任务被中断，请检查目标目录或清理临时文件。"
            } else if job.state == .queued {
                job.state = .cancelled; job.detail = "上次排队的任务未执行，可手动重试。"
            }
            return job
        }
    }
    public func save(_ jobs: [FileJob]) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let compact = jobs.map { original -> FileJob in
            var job=original; job.results=Array(job.results.suffix(20)); return job
        }
        let data=try JSONEncoder().encode(Document(version:1,jobs:compact))
        guard data.count <= 32*1024*1024 else { throw SiteStore.StoreError.unsupportedVersion }
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }
    public func stagingRecords(for id: String) throws -> [URL] {
        let folder=try folder(for:id).appendingPathComponent("Staging")
        guard FileManager.default.fileExists(atPath:folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private struct StageManifest: Decodable {
        let version: Int
        let id: String
        let path: String
        let destination: String
        let localRoot: String?
        let created: Bool
    }

    public func stagingKind(for id: String) -> StagingKind {
        guard let records = try? stagingRecords(for: id), !records.isEmpty else { return .none }
        for url in records {
            guard let manifest = try? decodeStageManifest(at: url),
                  let root = manifest.localRoot,
                  !root.isEmpty else {
                return .remote
            }
        }
        return .local
    }

    @discardableResult
    public func cleanLocalStaging(for id: String) throws -> Int {
        let records = try stagingRecords(for: id)
        var cleaned = 0
        for url in records {
            let manifest = try decodeStageManifest(at: url)
            guard manifest.version == 1,
                  isValidStageID(manifest.id),
                  url.lastPathComponent == "\(manifest.id).json",
                  manifest.created,
                  let localRoot = manifest.localRoot,
                  localRoot.hasPrefix("/"),
                  !localRoot.contains("\0"),
                  !manifest.path.isEmpty,
                  !manifest.path.hasPrefix("/"),
                  !manifest.path.contains("\0"),
                  !manifest.destination.contains("\0") else {
                throw StageCleanupError.invalidManifest
            }
            let pathComponents = manifest.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !pathComponents.isEmpty,
                  !pathComponents.contains(""),
                  !pathComponents.contains("."),
                  !pathComponents.contains(".."),
                  pathComponents.last == ".filemanager-\(manifest.id).part" else {
                throw StageCleanupError.invalidManifest
            }
            let pathParent = pathComponents.dropLast().joined(separator: "/")
            let destComponents = manifest.destination.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let destParent = destComponents.dropLast().joined(separator: "/")
            guard !manifest.destination.hasPrefix("/"),
                  !destComponents.contains(".."),
                  pathParent == destParent else {
                throw StageCleanupError.invalidManifest
            }

            // Walk ancestors from localRoot without following any symlinks.
            var cursor = localRoot
            for component in pathComponents.dropLast() {
                cursor = (cursor as NSString).appendingPathComponent(component)
                var st = stat()
                if lstat(cursor, &st) != 0 {
                    if errno == ENOENT { break }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                if (st.st_mode & S_IFMT) == S_IFLNK || (st.st_mode & S_IFMT) != S_IFDIR {
                    throw StageCleanupError.unsafeTarget
                }
            }

            let targetPath = pathComponents.reduce(localRoot) { ($0 as NSString).appendingPathComponent($1) }
            var targetStat = stat()
            if lstat(targetPath, &targetStat) == 0 {
                guard (targetStat.st_mode & S_IFMT) == S_IFREG else {
                    throw StageCleanupError.unsafeTarget
                }
                if unlink(targetPath) != 0 && errno != ENOENT {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            } else if errno != ENOENT {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }

            try FileManager.default.removeItem(at: url)
            cleaned += 1
        }
        return cleaned
    }

    private func decodeStageManifest(at url: URL) throws -> StageManifest {
        let data = try Data(contentsOf: url)
        guard data.count <= 64 * 1024 else { throw StageCleanupError.invalidManifest }
        return try JSONDecoder().decode(StageManifest.self, from: data)
    }

    private func isValidStageID(_ id: String) -> Bool {
        id.count == 32 && id.unicodeScalars.allSatisfy { ($0 >= "a" && $0 <= "f") || ($0 >= "0" && $0 <= "9") }
    }

    public enum StageCleanupError: LocalizedError {
        case invalidManifest, unsafeTarget
        public var errorDescription: String? {
            switch self {
            case .invalidManifest: return "本地临时文件记录无效，已保留供核对。"
            case .unsafeTarget: return "本地临时文件路径异常或包含符号链接，拒绝清理。"
            }
        }
    }
}
