import Foundation

public struct FileJob: Codable, Identifiable {
    public var id: String { request.id }
    public var request: HelperRequest
    public var siteID: UUID?
    public var title: String
    public var state: String
    public var detail: String
    public var done: Int64
    public var total: Int64
    public var results: [String] = []
    public var reportURL: URL?
    public var canRetry: Bool { ["failed", "cancelled", "uncertain"].contains(state) }
    public var stateLabel: String {
        ["queued":"等待中", "running":"执行中", "cancelling":"正在取消", "completed":"完成", "failed":"部分失败", "cancelled":"已取消", "uncertain":"需核对结果"][state] ?? state
    }
    public init(request: HelperRequest, siteID: UUID?, title: String, state: String = "queued", detail: String = "等待执行", done: Int64 = 0, total: Int64 = 0) {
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
            if ["running","cancelling"].contains(job.state) {
                job.state="uncertain"; job.detail="上次操作中断，请核对目标与临时文件；不会自动重放。"
            } else if job.state == "queued" {
                job.state="cancelled"; job.detail="上次排队任务未执行，可核对后手动重试。"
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
}
