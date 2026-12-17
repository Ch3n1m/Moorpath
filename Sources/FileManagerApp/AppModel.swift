import SwiftUI
import AppKit
import FileManagerCore

@MainActor final class AppModel: ObservableObject {
    @Published var jobs: [FileJob] = []
    @Published var conflictPolicy = "keepBoth"
    var activeJob: FileJob? { jobs.first { $0.state == "running" || $0.state == "cancelling" } }
    @Published private(set) var sessionReadOnly = false
    var canInspect: Bool { connected && !busy && !demo }
    var canOperate: Bool { canInspect && !sessionReadOnly }
    var canUpload: Bool { canQueueTransfer && !sessionReadOnly }
    var workspace: ServerWorkspace { selectedSite?.workspace ?? ServerWorkspace() }
    var canQueueTransfer: Bool { connected && (!busy || activeJob != nil) && !demo && !recoveryUnavailable }
    @Published var sites: [Site] = []
    @Published var selectedSiteID: UUID?
    @Published var entries: [RemoteEntry] = [] { didSet { cachedVisibleEntries = nil } }
    @Published var selection = Set<String>()
    @Published var currentPath = ""
    @Published var diskUsage: DiskUsage?
    @Published var diskStatus = "unavailable"
    @Published var filter = "" {
        didSet {
            cachedVisibleEntries = nil
            pruneSelection()
        }
    }
    @Published var showHidden = false {
        didSet {
            cachedVisibleEntries = nil
            pruneSelection()
        }
    }
    @Published var busy = false
    @Published var connected = false
    @Published var error: String?
    @Published var errorDiagnostic: String?
    @Published var notice: String?
    @Published var editingSite: Site?
    @Published var showConnectionSheet = false
    @Published var showPathSheet = false
    @Published var showTransfers = true
    @Published var storeUnavailable = false
    @Published var sortOrder = [KeyPathComparator(\RemoteEntry.name)] { didSet { cachedVisibleEntries = nil } }
    @Published private(set) var stagingKinds: [String: StagingKind] = [:]
    private var cachedVisibleEntries: [RemoteEntry]?
    let demo: Bool
    private let store: SiteStore
    private let jobStore = JobStore.standard
    @Published var recoveryUnavailable = false
    private let bridge = HelperBridge()
    private var reportHandles: [String: FileHandle] = [:]
    private var operation = UUID()
    private var backHistory: [String] = []
    private var forwardHistory: [String] = []
    private var disconnectedBySleep = false
    var canGoBack: Bool { !backHistory.isEmpty && !busy }
    var canGoForward: Bool { !forwardHistory.isEmpty && !busy }
    var selectedSite: Site? { sites.first { $0.id == selectedSiteID } }
    var selectedEntry: RemoteEntry? { visibleEntries.first { selection.contains($0.id) } }
    var visibleEntries: [RemoteEntry] {
        if let cachedVisibleEntries { return cachedVisibleEntries }
        let sorted = entries.filter { (showHidden || !$0.name.hasPrefix(".")) && (filter.isEmpty || $0.name.localizedStandardContains(filter)) }
            .sorted(using: sortOrder)
        let result = sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
        cachedVisibleEntries = result; return result
    }

    init(store: SiteStore = .standard, demo: Bool = false) {
        self.store = store; self.demo = demo
        if demo { loadDemo(); return }
        do { sites = try store.load(); selectedSiteID = sites.first?.id }
        catch { self.error = "读取站点配置失败：\(error.localizedDescription)"; storeUnavailable = true }
        do {
            jobs = try jobStore.load()
            refreshStagingStates()
            if jobs.contains(where: { $0.state == "uncertain" }) { notice = "已恢复上次中断的任务；请连接对应站点，核对目标或清理临时文件。" }
        } catch { recoveryUnavailable = true; self.error = "任务记录无法读取，已保留原文件并暂停写操作：" + error.localizedDescription }
        bridge.onEvent = { [weak self] response in self?.receiveEvent(response) }
        bridge.onUnexpectedExit = { [weak self] stderrTail in
            guard let self, self.connected else { return }
            for i in self.jobs.indices where ["queued", "running", "cancelling"].contains(self.jobs[i].state) {
                self.jobs[i].state = self.jobs[i].state == "queued" ? "cancelled" : "uncertain"
                self.jobs[i].detail = "连接中断；请核对已提交项目后重试。"
                try? self.reportHandles.removeValue(forKey:self.jobs[i].id)?.close()
            }
            self.diskUsage = nil; self.diskStatus = "unavailable"
            self.connected = false; self.busy = false; self.entries = []; self.selection = []
            self.error = "服务器连接已中断，请重新连接。"
            self.errorDiagnostic = stderrTail
            _ = self.persistJobs()
            self.refreshStagingStates()
        }
    }

    private func pruneSelection() {
        let visibleIDs = Set(visibleEntries.map(\.id))
        if !selection.isSubset(of: visibleIDs) {
            selection = selection.intersection(visibleIDs)
        }
    }

    func revealSupportFolder() {
        let folder = store.url.deletingLastPathComponent()
        let target = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    func save(_ site: Site, connectAfterSave: Bool) throws {
        guard !storeUnavailable else { throw SiteStore.StoreError.unsupportedVersion }
        let site = try site.validated()
        var newSites = sites
        var existing: Site?
        if let index = newSites.firstIndex(where: {$0.id == site.id}) {
            existing = newSites[index]
            var updated = site
            if !site.sameConnection(as: newSites[index]) { updated.workspace = nil }
            newSites[index] = updated
        } else {
            newSites.append(site)
        }

        let isEditingSelected = site.id == selectedSiteID
        let connectionChanged = existing.map { !site.sameConnection(as: $0) || site.readOnly != $0.readOnly } ?? true
        let needsDisconnect = connectAfterSave || (isEditingSelected && (connected || busy) && connectionChanged)

        if needsDisconnect && !confirmStopActiveJob() { return }

        if !demo { try store.save(newSites) }
        sites = newSites
        if needsDisconnect {
            disconnect()
            selectedSiteID = site.id
        } else if (existing == nil || selectedSiteID == nil) && !connected && !busy {
            selectedSiteID = site.id
        }
        showConnectionSheet = false
        if connectAfterSave { connect() }
    }
    func removeSite(_ id: UUID) {
        guard !storeUnavailable else { return }
        let isSelected = (id == selectedSiteID)
        if isSelected && (connected || busy) && !confirmStopActiveJob() { return }
        let updated = sites.filter { $0.id != id }
        do {
            if !demo { try store.save(updated) }
            if isSelected {
                disconnect()
                sites = updated
                selectedSiteID = sites.first?.id
            } else {
                sites = updated
            }
        } catch { self.error = error.localizedDescription }
    }
    func removeSelectedSite() {
        guard let selectedSiteID else { return }
        removeSite(selectedSiteID)
    }
    func chooseSite(_ id: UUID) {
        guard id != selectedSiteID else { return }
        if (connected || busy) && !confirmStopActiveJob() { return }
        disconnect(); selectedSiteID = id; filter = ""
    }
    func newSite() { editingSite = nil; showConnectionSheet = true }
    func editSite() { editingSite = selectedSite; showConnectionSheet = true }
    func connect() {
        guard let site = selectedSite, !busy else { return }
        if demo { notice = "演示模式不会连接服务器。退出后正常启动可使用真实连接。"; return }
        disconnect(); busy = true; error = nil; errorDiagnostic = nil; notice = nil
        disconnectedBySleep = false
        let token = operation
        Task {
            do {
                try bridge.start()
                let result = try await bridge.request(HelperRequest(method:"connect", site:site))
                guard token == operation else { return }
                sessionReadOnly = site.readOnly == true
                apply(result); connected = true; busy = false
            } catch {
                guard token == operation else { return }
                bridge.stop(); busy = false; connected = false
                self.error = error.localizedDescription
                self.errorDiagnostic = (error as? BridgeError)?.diagnostic
            }
        }
    }
    func navigate(_ path: String, recordHistory: Bool = true, historyStep: Int = 0) {
        guard connected, !busy else { return }
        if demo { notice = "这是布局演示，目录导航仅在真实连接中可用。"; return }
        let token = operation, oldPath = currentPath
        busy = true; error = nil; errorDiagnostic = nil; notice = nil
        Task {
            do {
                let result = try await bridge.request(HelperRequest(method:"list", path:path))
                guard token == operation else { return }
                if recordHistory, let newPath = result.path, newPath != oldPath {
                    backHistory.append(oldPath); forwardHistory.removeAll()
                }
                if historyStep < 0 { _ = backHistory.popLast(); forwardHistory.append(oldPath) }
                if historyStep > 0 { _ = forwardHistory.popLast(); backHistory.append(oldPath) }
                apply(result); busy = false
            } catch {
                guard token == operation else { return }
                busy = false; self.error = error.localizedDescription
            }
        }
    }
    func updateWorkspace(_ change: (inout ServerWorkspace) -> Void) {
        guard let index = sites.firstIndex(where: { $0.id == selectedSiteID }), !storeUnavailable else { return }
        var updated = sites, value = workspace
        change(&value); updated[index].workspace = value.sanitized()
        do { if !demo { try store.save(updated) }; sites = updated }
        catch { self.error = "无法保存常用位置：" + error.localizedDescription }
    }
    func togglePin(_ path: String) {
        guard ServerWorkspace.valid(path) else { return }
        if !workspace.pinned.contains(path), workspace.pinned.count >= 20 {
            notice = "每台服务器最多固定 20 个目录，请先移除不再使用的位置。"; return
        }
        updateWorkspace { value in
            if value.pinned.contains(path) { value.pinned.removeAll { $0 == path } }
            else { value.pinned.append(path) }
        }
    }
    func copyPaths() {
        let paths = visibleEntries.filter { selection.contains($0.id) }.map(\.path)
        let value = paths.isEmpty ? currentPath : paths.joined(separator: "\n")
        guard connected, !value.isEmpty else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
    }
    func refresh() { navigate(currentPath, recordHistory:false) }
    func goUp() { navigate(RemotePath.parent(of:currentPath)) }
    func goBack() {
        guard let path = backHistory.last else { return }
        navigate(path,recordHistory:false,historyStep:-1)
    }
    func goForward() {
        guard let path = forwardHistory.last else { return }
        navigate(path,recordHistory:false,historyStep:1)
    }
    func open(_ entry: RemoteEntry) {
        if entry.isDirectory { navigate(entry.path) }
        else if entry.isLink { notice = "符号链接不会自动跟随或传输。可在路径栏显式进入已知目标目录。" }
        else { selection = [entry.id]; downloadSelection() }
    }
    func disconnect() {
        for i in jobs.indices where ["running", "cancelling", "queued"].contains(jobs[i].state) {
            jobs[i].state = jobs[i].state == "queued" ? "cancelled" : "uncertain"
            jobs[i].detail = "连接已停止；已提交的项目不会回滚。请核对目标后重试。"
        }
        for handle in reportHandles.values { try? handle.close() }; reportHandles.removeAll()
        _ = persistJobs()
        refreshStagingStates()
        operation = UUID(); bridge.stop()
        busy = false; connected = false; entries = []; selection = []; currentPath = ""
        sessionReadOnly = false
        diskUsage = nil; diskStatus = "unavailable"
        backHistory = []; forwardHistory = []; notice = nil; error = nil; errorDiagnostic = nil
    }
    func enqueue(_ method: String, path: String, destination: String? = nil, title: String,
                 policy: String? = nil, permissions: UInt32? = nil, start: Bool = true) {
        guard connected, !demo, !recoveryUnavailable else { return }
        guard ServerSafety.allows(method, readOnly: sessionReadOnly) else {
            error = "当前连接为只读。请编辑服务器设置并重新连接后修改文件。"; return
        }
        guard jobs.count < 500 else { error="任务历史已达 500 条，请清除已结束任务后继续。"; return }
        guard jobs.filter({ ["queued", "running", "cancelling"].contains($0.state) }).count < 100 else {
            error = "队列最多容纳 100 个任务，请完成后再添加。"; return
        }
        var request = HelperRequest(method:method,path:path)
        request.site = selectedSite
        request.site?.workspace = nil
        request.destination = destination; request.policy = policy ?? conflictPolicy; request.permissions = permissions
        var job = FileJob(request:request,siteID:selectedSiteID,title:title)
        do {
            let directory = try jobStore.folder(for:request.id)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let staging = directory.appendingPathComponent("Staging")
            try FileManager.default.createDirectory(at:staging,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            job.request.recovery = staging.path
            let url = directory.appendingPathComponent("任务报告.txt")
            guard FileManager.default.createFile(atPath:url.path,contents:Data((title + "\n").utf8),attributes:[.posixPermissions:0o600]) else { throw BridgeError.remote("无法创建任务报告") }
            let handle = try FileHandle(forWritingTo:url); try handle.seekToEnd()
            reportHandles[request.id] = handle; job.reportURL = url
        } catch { self.error = "无法建立逐项报告，任务未启动：" + error.localizedDescription; return }
        jobs.append(job); showTransfers = true
        guard persistJobs() else {
            jobs.removeAll { $0.id == request.id }
            try? reportHandles.removeValue(forKey: request.id)?.close()
            if let url = job.reportURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            return
        }
        if start { startNextJob() }
    }
    func receiveEvent(_ response: HelperResponse) {
        guard let i = jobs.firstIndex(where: { $0.id == response.id }) else { return }
        if response.event == "progress" {
            jobs[i].done = response.done ?? 0; jobs[i].total = response.total ?? 0
            jobs[i].detail = response.path ?? "正在传输"
        } else if response.event == "item" {
            let label = ["completed":"完成", "skipped":"跳过", "failed":"失败", "warning":"提示"][response.status ?? ""] ?? "结果"
            jobs[i].results.append("\(label) · \(response.path ?? "")\(response.error.map { "：" + $0 } ?? "")")
            if jobs[i].results.count > 200 { jobs[i].results.removeFirst() }
            jobs[i].detail = jobs[i].results.last ?? ""
            do { try reportHandles[response.id]?.write(contentsOf:Data((jobs[i].detail + "\n").utf8)) }
            catch { self.error = "任务报告写入失败，请保留当前结果并检查本地磁盘。"; cancelJob(response.id) }
        }
    }
    func startNextJob() {
        guard connected, !busy, !recoveryUnavailable, activeJob == nil,
              let index = jobs.firstIndex(where: { $0.state == "queued" && $0.siteID == selectedSiteID }) else { return }
        let request = jobs[index].request, token = operation
        guard ServerSafety.allows(request.method, readOnly: sessionReadOnly) else {
            cancelJob(request.id); startNextJob(); return
        }
        jobs[index].state = "running"
        guard persistJobs() else { jobs[index].state = "cancelled"; return }
        busy = true; error = nil
        Task {
            do {
                let result = try await bridge.request(request)
                guard token == operation, let i = jobs.firstIndex(where: { $0.id == request.id }) else { return }
                jobs[i].state = result.status ?? "failed"
                jobs[i].detail = "完成 \(result.succeeded ?? 0) · 跳过 \(result.skipped ?? 0) · 失败 \(result.failed ?? 0)"
                if result.status == "uncertain" { jobs[i].detail += " · 连接中断，提交结果须核对" }
                diskUsage = nil; diskStatus = "unavailable"
                // Refresh only after the job, so queued directory reads cannot block cancellation.
                if connected, let listing = try? await bridge.request(HelperRequest(method:"list",path:currentPath)) {
                    guard token == operation else { return }; apply(listing)
                }
            } catch {
                guard token == operation, let i = jobs.firstIndex(where: { $0.id == request.id }) else { return }
                diskUsage = nil; diskStatus = "unavailable"
                jobs[i].state = "uncertain"; jobs[i].detail = "操作未确认，请检查目标。" + error.localizedDescription
                self.error = jobs[i].detail
            }
            guard token == operation else { return }
            try? reportHandles.removeValue(forKey:request.id)?.close()
            _ = persistJobs()
            refreshStagingStates()
            busy = false; startNextJob()
        }
    }
    func cancelJob(_ id: String) {
        guard !demo else { return }
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        if jobs[i].state == "queued" { jobs[i].state = "cancelled"; jobs[i].detail = "尚未执行"; try? reportHandles.removeValue(forKey:id)?.close(); _ = persistJobs(); return }
        guard jobs[i].state == "running" else { return }
        jobs[i].state = "cancelling"; jobs[i].detail = "等待当前数据块结束；已完成项目不会回滚"
        _ = persistJobs()
        var request = HelperRequest(method:"cancel"); request.target = id
        Task { _ = try? await bridge.request(request) }
    }
    func retryJob(_ id: String) {
        guard canInspect, let job = jobs.first(where: { $0.id == id }), job.canRetry,
              job.siteID == selectedSiteID else { return }
        guard ServerSafety.allows(job.request.method, readOnly: sessionReadOnly) else { error="当前连接为只读，不能重试写操作。"; return }
        guard job.request.site?.sameConnection(as: selectedSite) == true else { error="站点配置已变更，请恢复原连接配置后处理此任务。"; return }
        let alert = NSAlert(); alert.messageText = "重新执行此任务？"
        alert.informativeText = "请先核对目标。重试从头开始，已完成项目仍然存在；保留两者可能生成副本。"
        alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"重新执行")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        enqueue(job.request.method,path:job.request.path ?? "",destination:job.request.destination,
                title:job.title,policy:job.request.policy,permissions:job.request.permissions)
    }
    func showJobDetails(_ id: String) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        let alert = NSAlert(); alert.messageText = job.title + " · " + job.stateLabel
        alert.informativeText = job.detail + "\n最近 200 条逐项结果："
        let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:620,height:260)); scroll.hasVerticalScroller = true
        let text = NSTextView(frame:scroll.bounds); text.isEditable = false; text.string = job.results.joined(separator:"\n")
        text.isVerticallyResizable = true; text.autoresizingMask = [.width]; scroll.documentView = text
        alert.accessoryView = scroll; alert.addButton(withTitle:"关闭")
        if job.reportURL != nil { alert.addButton(withTitle:"导出完整报告…") }
        if alert.runModal() == .alertSecondButtonReturn, let source = job.reportURL {
            let panel = NSSavePanel(); panel.nameFieldStringValue = "Moorpath-任务报告.txt"
            if panel.runModal() == .OK, let destination = panel.url {
                do { try Data(contentsOf:source).write(to:destination,options:.atomic) }
                catch { self.error = "报告导出失败：" + error.localizedDescription }
            }
        }
    }
    func clearFinishedJobs() {
        let finished = jobs.filter { !["queued", "running", "cancelling"].contains($0.state) && !hasStaging($0.id) }
        for job in finished {
            try? reportHandles.removeValue(forKey:job.id)?.close()
            if let url = job.reportURL { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
        }
        jobs.removeAll { job in finished.contains { $0.id == job.id } }
        _ = persistJobs()
        refreshStagingStates()
    }
    @discardableResult private func persistJobs() -> Bool {
        if demo { return true }
        guard !recoveryUnavailable else { return false }
        do { try jobStore.save(jobs); return true }
        catch { recoveryUnavailable = true; self.error = "保存任务记录失败，已暂停新的写操作：" + error.localizedDescription; return false }
    }
    func refreshStagingStates() {
        guard !demo else { return }
        var next: [String: StagingKind] = [:]
        for job in jobs {
            let kind = jobStore.stagingKind(for: job.id)
            if kind != .none { next[job.id] = kind }
        }
        stagingKinds = next
    }
    func stagingKind(for id: String) -> StagingKind {
        demo ? .none : (stagingKinds[id] ?? .none)
    }
    func hasStaging(_ id: String) -> Bool {
        stagingKind(for: id) != .none
    }
    func cleanupStaging(_ id: String) {
        let kind = stagingKind(for: id)
        guard kind != .none, let job = jobs.first(where: { $0.id == id }) else { return }
        if kind == .local {
            let alert = NSAlert()
            alert.messageText = "清理此任务的本地临时文件？"
            alert.informativeText = "仅删除本机未完成的 .part 临时文件与记录，不影响已有目标文件。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "清理")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            do {
                _ = try jobStore.cleanLocalStaging(for: id)
                refreshStagingStates()
                notice = "已清理本地临时文件。"
            } catch { self.error = error.localizedDescription }
            return
        }
        guard canOperate, job.siteID == selectedSiteID else { return }
        guard job.request.site?.sameConnection(as: selectedSite) == true else { error = "站点配置已变更，不能清理旧站点的临时文件。"; return }
        do {
            let records = try jobStore.stagingRecords(for: id)
            guard !records.isEmpty else { refreshStagingStates(); notice = "没有待清理临时文件。"; return }
            let alert = NSAlert(); alert.messageText = "清理此任务的临时文件？"
            alert.informativeText = "仅检查并删除此任务记录的临时文件，不删除完整目标。记录不匹配或遇到链接时会拒绝清理。"
            alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "检查并清理")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            for record in records { enqueue("cleanup", path: record.path, title: "临时文件清理 · " + job.title, start: false) }
            startNextJob()
        } catch { self.error = error.localizedDescription }
    }
    private func confirmStopActiveJob() -> Bool {
        guard activeJob != nil else { return true }
        let alert = NSAlert(); alert.messageText = "停止任务并断开连接？"
        alert.informativeText = "已传输的文件会保留，未完成任务会保留在列表中供核对。"
        alert.addButton(withTitle: "继续任务"); alert.addButton(withTitle: "断开")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func prepareForSleep() {
        guard connected || busy else { return }
        disconnectedBySleep = true
        disconnect()
        notice = "系统进入睡眠，连接已安全停止。唤醒后请重新连接。"
    }
    func handleWake() {
        guard !demo, disconnectedBySleep else { return }
        disconnectedBySleep = false
        notice = "系统已唤醒，请重新连接服务器。"
    }
    func confirmDisconnect() {
        guard confirmStopActiveJob() else { return }
        disconnect()
    }
    private func apply(_ response: HelperResponse) {
        diskUsage = response.disk.flatMap { $0.isValid ? $0 : nil }
        diskStatus = response.diskStatus ?? "unavailable"
        currentPath = response.path ?? "."; entries = response.entries ?? []; selection = []
        if workspace.recent.first != currentPath { updateWorkspace { $0.visit(currentPath) } }
        if response.truncated == true { notice = "部分项目未显示：超过 10,000 项或文件名不是有效 UTF-8。筛选仅针对已加载结果。" }
    }
    private func loadDemo() {
        sites = [Site(name:"Production",host:"web-01.example.com",user:"deploy"),
                 Site(name:"Staging",host:"staging.example.com"), Site(name:"Backup",host:"backup.example.com")]
        diskUsage = DiskUsage(total:25_000_000_000, used:18_000_000_000, available:7_000_000_000)
        diskStatus = "available"
        // Explicit demo-only fixtures for capacity states and narrow-window QA.
        if CommandLine.arguments.contains("--demo-disk-unavailable") { diskUsage = nil; diskStatus = "unsupported" }
        if CommandLine.arguments.contains("--demo-disk-full") { diskUsage = DiskUsage(total:25_000_000_000,used:25_000_000_000,available:0) }
        if CommandLine.arguments.contains("--demo-long-name") { sites[0].name = "Production · Asia Shanghai · Application Server" }
        selectedSiteID = sites[0].id; currentPath = "/var/www/website"; connected = true
        sites[0].workspace = ServerWorkspace(pinned: ["/var/www/website", "/var/log"], recent: ["/var/www/website", "/etc/nginx"])
        let names = ["assets","config","logs","public","index.html","nginx.conf",".env.production","server.key"]
        entries = names.enumerated().map { index,name in
            RemoteEntry(name:name,path:currentPath+"/"+name,size:index<4 ? 0 : Int64((12-index)*1024),
                modified:1_789_776_120,mode:index<4 ? "drwxr-xr-x" : "-rw-r--r--",kind:index<4 ? "directory" : "file")
        }
        if CommandLine.arguments.contains("--demo-read-only") { sessionReadOnly = true }
        if CommandLine.arguments.contains("--demo-paths") { showPathSheet = true }
        if CommandLine.arguments.contains("--demo-disconnected") { connected = false; entries = []; currentPath = "" }
        selection = [currentPath+"/index.html"]
        jobs = [FileJob(request:HelperRequest(method:"upload"),siteID:selectedSiteID,title:"上传 · release.zip",state:"running",detail:"release.zip · 124 MB / 200 MB",done:124_000_000,total:200_000_000),
                FileJob(request:HelperRequest(method:"download"),siteID:selectedSiteID,title:"下载 · access.log",state:"completed",detail:"完成 1 · 跳过 0 · 失败 0")]

    }
}
