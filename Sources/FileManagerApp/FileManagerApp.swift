import SwiftUI
import AppKit

@main struct FileManagerApplication: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel(demo:CommandLine.arguments.contains("--demo"))
    @AppStorage("appearance") private var appearance = "system"
    private var colorScheme: ColorScheme? {
        if CommandLine.arguments.contains("--dark") { return .dark }
        if CommandLine.arguments.contains("--light") { return .light }
        return appearance == "dark" ? .dark : appearance == "light" ? .light : nil
    }
    var body: some Scene {
        Window("Moorpath · 泊径",id:"main") {
            MainView().environmentObject(model).preferredColorScheme(colorScheme)
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) { _ in model.prepareForSleep() }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification)) { _ in
                    if !model.demo { model.notice="系统已唤醒。请重新连接服务器，未完成写任务不会自动重放。" }
                }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in model.disconnect() }
        }
        .defaultSize(width:1180,height:780)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing:.newItem) {
                Button("添加服务器",action:model.newSite).keyboardShortcut("n")
            }
            CommandMenu("连接") {
                Button("连接",action:model.connect).disabled(model.selectedSite == nil || model.busy || model.connected)
                Button("断开 / 取消",action:model.confirmDisconnect).disabled(!model.connected && !model.busy)
                Divider()
                Button("编辑服务器",action:model.editSite).disabled(model.selectedSite == nil)
            }
            CommandMenu("文件操作") {
                Button("上传…",action:model.uploadPanel).keyboardShortcut("u",modifiers:[.command,.shift]).disabled(!model.canUpload)
                Button("下载…",action:model.downloadSelection).keyboardShortcut("d",modifiers:[.command,.shift]).disabled(!model.canQueueTransfer || model.selection.isEmpty)
                Divider()
                Button("新建文件夹…") {model.createItem(directory:true)}.keyboardShortcut("n",modifiers:[.command,.shift]).disabled(!model.canOperate)
                Button("新建空文件…") {model.createItem(directory:false)}.disabled(!model.canOperate)
                Button("重命名…",action:model.renameSelection).disabled(!model.canOperate || model.selection.count != 1)
                Button("复制到…") {model.relocateSelection(copy:true)}.disabled(!model.canOperate || model.selection.isEmpty)
                Button("移动到…") {model.relocateSelection(copy:false)}.disabled(!model.canOperate || model.selection.isEmpty)
                Button("属性与权限…",action:model.attributes).keyboardShortcut("i").disabled(!model.canInspect || model.selection.count != 1)
                Divider()
                Button("永久删除…",action:model.deleteSelection).keyboardShortcut(.delete,modifiers:[.command]).disabled(!model.canOperate || model.selection.isEmpty)
            }
            CommandMenu("浏览") {
                Button("刷新",action:model.refresh).keyboardShortcut("r").disabled(!model.connected || model.busy)
                Button("上级目录",action:model.goUp).keyboardShortcut(.upArrow).disabled(!model.connected || model.busy)
                Button("进入所选目录") { if let entry=model.selectedEntry {model.open(entry)} }
                    .keyboardShortcut(.downArrow).disabled(model.selectedEntry?.isDirectory != true || model.busy)
                Button("前往目录…") {model.showPathSheet=true}.keyboardShortcut("g",modifiers:[.command,.shift]).disabled(!model.connected || model.busy)
                Button("快速前往…") {model.showPathSheet=true}.keyboardShortcut("k").disabled(!model.connected || model.busy)
                Button("复制绝对路径", action:model.copyPaths).keyboardShortcut("c", modifiers:[.command,.option]).disabled(!model.connected)
                Button("固定 / 取消固定当前目录") {model.togglePin(model.currentPath)}.disabled(!model.connected)
                Toggle("显示隐藏文件",isOn:$model.showHidden).keyboardShortcut(".",modifiers:[.command,.shift])
            }
            CommandGroup(after:.toolbar) {
                Picker("外观",selection:$appearance) {
                    Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark")
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        // Render our own demo window for repeatable visual QA; never captures other apps.
        if CommandLine.arguments.contains("--demo"), let argument = CommandLine.arguments.first(where:{$0.hasPrefix("--snapshot=")}) {
            let path=String(argument.dropFirst("--snapshot=".count))
            DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                if CommandLine.arguments.contains("--compact"), let window=NSApp.windows.first(where:{$0.isVisible}) {
                    window.setContentSize(NSSize(width:980,height:660))
                    window.contentView?.layoutSubtreeIfNeeded()
                }
                // SwiftUI needs a run-loop turn to settle after an AppKit resize.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
                    guard let view=NSApp.windows.first(where:{$0.isVisible})?.contentView,
                          let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {NSApp.terminate(nil); return}
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    if let data=bitmap.representation(using:.png,properties:[:]) {try? data.write(to:URL(fileURLWithPath:path))}
                    NSApp.terminate(nil)
                }
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}
