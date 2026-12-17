import AppKit
import SwiftUI
import FileManagerCore

@MainActor extension AppModel {
    func uploadPanel() {
        guard canUpload else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "上传"
        panel.message = "上传到 \(currentPath)（同名：\(policyLabel)）"
        if panel.runModal() == .OK { upload(panel.urls) }
    }

    var policyLabel: String {
        ["keepBoth": "保留两者", "skip": "跳过", "replace": "替换文件、合并目录"][conflictPolicy] ?? "保留两者"
    }

    func upload(_ urls: [URL]) {
        guard canUpload else { return }
        for url in urls where url.isFileURL {
            enqueue("upload", path: url.path, destination: join(currentPath, url.lastPathComponent), title: "上传 · \(url.lastPathComponent)", start: false)
        }
        startNextJob()
    }

    func downloadSelection() {
        guard canQueueTransfer, !selection.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "下载到此处"
        panel.message = "同名：\(policyLabel)（符号链接与特殊文件将跳过）"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        for entry in visibleEntries where selection.contains(entry.id) {
            enqueue("download", path: entry.path, destination: folder.appendingPathComponent(entry.name).path, title: "下载 · \(entry.name)", start: false)
        }
        startNextJob()
    }

    func createItem(directory: Bool) {
        guard canOperate,
              let name = askText(directory ? "新建文件夹" : "新建空文件", message: "名称不能包含 /，不会覆盖已有项目。", initial: directory ? "新建文件夹" : "untitled.txt"),
              validName(name) else { return }
        var request = HelperRequest(method: directory ? "mkdir" : "create", path: join(currentPath, name))
        request.site = selectedSite
        request.site?.workspace = nil
        performQuickOperations([request])
    }

    func renameSelection() {
        guard canOperate, let entry = selectedEntry,
              let name = askText("重命名", message: "输入新名称：", initial: entry.name),
              validName(name) else { return }
        if name == entry.name { return }
        var request = HelperRequest(method: "move", path: entry.path)
        request.destination = join(RemotePath.parent(of: entry.path), name)
        request.policy = "error"
        request.site = selectedSite
        request.site?.workspace = nil
        performQuickOperations([request])
    }

    func relocateSelection(copy: Bool) {
        guard canOperate, !selection.isEmpty,
              let directory = askText(copy ? "复制到目录" : "移动到目录",
                                      message: copy ? "输入服务器上的目标目录绝对路径：" : "输入目标目录的绝对路径（不会覆盖同名项目）：",
                                      initial: currentPath) else { return }
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains("\0") else {
            error = "请输入以 / 开头的绝对目录路径。"
            return
        }
        let targets = visibleEntries.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        if copy {
            for entry in targets {
                enqueue("copy", path: entry.path, destination: join(trimmed, entry.name), title: "复制 · \(entry.name)", start: false)
            }
            startNextJob()
        } else {
            let requests = targets.map { entry -> HelperRequest in
                var request = HelperRequest(method: "move", path: entry.path)
                request.destination = join(trimmed, entry.name)
                request.policy = conflictPolicy
                request.site = selectedSite
                request.site?.workspace = nil
                return request
            }
            performQuickOperations(requests)
        }
    }

    func deleteSelection() {
        guard canOperate, !selection.isEmpty else { return }
        let targets = visibleEntries.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "永久删除 \(targets.count) 个项目？"
        let preview = targets.prefix(5).map(\.name).joined(separator: "\n")
        let more = targets.count > 5 ? "\n……等共 \(targets.count) 项" : ""
        alert.informativeText = "文件夹将被递归删除；符号链接仅删除链接本身。此操作无法撤销。\n\n" + preview + more
        let cancelButton = alert.addButton(withTitle: "取消")
        cancelButton.keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "永久删除")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let requests = targets.map { entry -> HelperRequest in
            var request = HelperRequest(method: "delete", path: entry.path)
            request.site = selectedSite
            request.site?.workspace = nil
            return request
        }
        performQuickOperations(requests)
    }

    func attributes() {
        guard canInspect, let entry = selectedEntry else { return }
        let formattedSize = entry.isDirectory
            ? "—"
            : "\(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))（\(entry.size) 字节）"
        let formattedDate = Self.attributeDateFormatter.string(from: Date(timeIntervalSince1970: Double(entry.modified)))
        var lines = [
            "路径：\(entry.path)",
            "类型：\(entry.kindLabel) · 大小：\(formattedSize)",
            "权限：\(entry.mode)\(entry.octalMode.map { " (\($0))" } ?? "")",
            "修改：\(formattedDate)"
        ]
        if let target = entry.target, !target.isEmpty {
            lines.append("指向：\(target)")
        }
        let infoText = lines.joined(separator: "\n")

        if sessionReadOnly || entry.isLink {
            let alert = NSAlert()
            alert.messageText = sessionReadOnly ? "文件属性（只读连接）" : "文件属性"
            alert.informativeText = infoText
            let closeButton = alert.addButton(withTitle: "关闭")
            closeButton.keyEquivalent = "\u{1b}"
            alert.runModal()
            return
        }

        let prompt = infoText + "\n\n如需修改权限，请输入八进制权限（如 644、0644 或 755）："
        guard let raw = askText("属性与权限", message: prompt, initial: entry.octalMode ?? "") else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = (trimmed.count == 4 && trimmed.hasPrefix("0")) ? String(trimmed.dropFirst()) : trimmed
        guard normalized.count == 3, normalized.allSatisfy({ "01234567".contains($0) }), let mode = UInt32(normalized, radix: 8) else {
            error = "请输入三位或四位八进制权限（例如 644 或 0755）。"
            return
        }
        if normalized == entry.octalMode { return }
        guard !sessionReadOnly else { error = "当前为只读连接，不能修改权限。"; return }
        if ServerSafety.sensitive(entry.path), mode & 0o077 != 0 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "确认放宽敏感文件权限？"
            alert.informativeText = "\(entry.path)\n权限 \(normalized) 会允许同组或其他账号访问该密钥/凭据文件，请确认需要此设置。"
            let cancelButton = alert.addButton(withTitle: "取消")
            cancelButton.keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "修改权限")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        var request = HelperRequest(method: "chmod", path: entry.path)
        request.permissions = mode
        request.site = selectedSite
        request.site?.workspace = nil
        performQuickOperations([request])
    }

    private static let attributeDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        return formatter
    }()

    func askText(_ title: String, message: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 440, height: 26)
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        let cancelButton = alert.addButton(withTitle: "取消")
        cancelButton.keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func validName(_ name: String) -> Bool {
        let valid = !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
        if !valid { error = "名称不能为空，且不能包含 / 或为 .、..。" }
        return valid
    }

    func join(_ directory: String, _ name: String) -> String {
        directory == "/" ? "/" + name : directory + "/" + name
    }
}
