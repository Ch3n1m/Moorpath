import AppKit
import SwiftUI
import FileManagerCore

@MainActor extension AppModel {
    func uploadPanel() {
        guard canUpload else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true; panel.prompt = "上传"; panel.message = "上传到 \(currentPath)；同名处理：\(policyLabel)"
        if panel.runModal() == .OK { upload(panel.urls) }
    }
    var policyLabel: String { ["keepBoth":"保留两者", "skip":"跳过", "replace":"替换文件、合并目录"][conflictPolicy] ?? "保留两者" }
    func upload(_ urls: [URL]) {
        guard canUpload else { return }
        for url in urls where url.isFileURL {
            enqueue("upload", path:url.path, destination:join(currentPath,url.lastPathComponent), title:"上传 · \(url.lastPathComponent)", start:false)
        }
        startNextJob()
    }
    func downloadSelection() {
        guard canQueueTransfer, !selection.isEmpty else { return }
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true
        panel.prompt="下载到此处";panel.message="同名处理：\(policyLabel)；链接和特殊文件将跳过。"
        guard panel.runModal() == .OK, let folder=panel.url else {return}
        for entry in visibleEntries where selection.contains(entry.id) {
            enqueue("download",path:entry.path,destination:folder.appendingPathComponent(entry.name).path,title:"下载 · \(entry.name)",start:false)
        }
        startNextJob()
    }
    func createItem(directory: Bool) {
        guard canOperate, let name=askText(directory ? "新建文件夹" : "新建空文件",message:"名称不能包含 /，已有项目不会被覆盖。",initial:directory ? "新建文件夹" : "untitled.txt"), validName(name) else {return}
        enqueue(directory ? "mkdir" : "create",path:join(currentPath,name),title:"新建 · \(name)")
    }
    func renameSelection() {
        guard canOperate, let entry=selectedEntry, let name=askText("重命名",message:"已有同名项目不会被覆盖。",initial:entry.name), validName(name) else {return}
        enqueue("move",path:entry.path,destination:join(RemotePath.parent(of:entry.path),name),title:"重命名 · \(entry.name)",policy:"error")
    }
    func relocateSelection(copy: Bool) {
        guard canOperate, !selection.isEmpty, let directory=askText(copy ? "复制到目录" : "移动到目录",message:"填写服务器上已存在的绝对目录路径。复制通过本机传输；移动不会覆盖已有目标。",initial:currentPath), directory.hasPrefix("/"), !directory.contains("\0") else {return}
        for entry in visibleEntries where selection.contains(entry.id) {
            enqueue(copy ? "copy" : "move",path:entry.path,destination:join(directory,entry.name),title:"\(copy ? "复制" : "移动") · \(entry.name)",start:false)
        }
        startNextJob()
    }
    func deleteSelection() {
        guard canOperate, !selection.isEmpty else {return}
        let targets = visibleEntries.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        let alert=NSAlert();alert.alertStyle = .warning;alert.messageText="永久删除 \(targets.count) 个项目？"
        alert.informativeText="文件夹将递归删除；符号链接只删除链接。此操作没有废纸篓，也不能撤销。\n" + targets.prefix(5).map(\.name).joined(separator:"\n")
        alert.addButton(withTitle:"取消");alert.addButton(withTitle:"永久删除")
        guard alert.runModal() == .alertSecondButtonReturn else {return}
        for entry in targets { enqueue("delete",path:entry.path,title:"删除 · \(entry.name)",start:false) }
        startNextJob()
    }
    func attributes() {
        guard canInspect, let entry=selectedEntry else{return}
        let text="\(entry.path)\n类型：\(entry.kind) · \(entry.size) 字节\n权限：\(entry.mode)\n修改：\(Date(timeIntervalSince1970:Double(entry.modified)))\n填写三位八进制权限可修改，例如 644 或 755；留空仅查看。"
        if sessionReadOnly {
            let alert = NSAlert(); alert.messageText = "属性 · 只读连接"
            alert.informativeText = "\(entry.path)\n类型：\(entry.kind) · \(entry.size) 字节\n权限：\(entry.mode)\n修改：\(Date(timeIntervalSince1970:Double(entry.modified)))"
            alert.addButton(withTitle: "关闭"); alert.runModal(); return
        }
        guard let value=askText("属性与权限",message:text,initial:""), !value.isEmpty else{return}
        guard value.count==3, value.allSatisfy({"01234567".contains($0)}), let mode=UInt32(value,radix:8), !entry.isLink else {error="请输入三位八进制权限；符号链接不支持修改。";return}
        guard !sessionReadOnly else { error="当前连接为只读，不能修改权限。"; return }
        if ServerSafety.sensitive(entry.path), mode & 0o077 != 0 {
            let alert = NSAlert(); alert.alertStyle = .warning
            alert.messageText = "允许其他账号访问敏感文件？"
            alert.informativeText = "\(entry.path)\n该名称可能对应密钥或凭据。权限 \(value) 会向组或其他用户开放访问；请确认这是有意设置。"
            alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "修改权限")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        enqueue("chmod",path:entry.path,title:"权限 · \(entry.name)",permissions:mode)
    }
    func askText(_ title:String,message:String,initial:String) -> String? {
        let alert=NSAlert();alert.messageText=title;alert.informativeText=message
        let field=NSTextField(string:initial);field.frame=NSRect(x:0,y:0,width:440,height:26)
        alert.accessoryView=field;alert.addButton(withTitle:"确定");alert.addButton(withTitle:"取消")
        alert.window.initialFirstResponder=field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
    func validName(_ name:String)->Bool {
        let valid = !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
        if !valid {error="文件名不能为空，不能包含 / 或是 .、..。"};return valid
    }
    func join(_ directory:String,_ name:String)->String {directory == "/" ? "/"+name : directory+"/"+name}
}
