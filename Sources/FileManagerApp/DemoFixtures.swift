import AppKit
import Foundation
import FileManagerCore

@MainActor enum DemoRunner {
    static func scheduleSnapshotIfRequested() {
        // Render our own demo window for repeatable visual QA; never captures other apps.
        guard CommandLine.arguments.contains("--demo"),
              let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot=") }) else {
            return
        }
        let path = String(argument.dropFirst("--snapshot=".count))
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            #if DEBUG
            if CommandLine.arguments.contains("--compact"), let window = NSApp.windows.first(where: { $0.isVisible }) {
                window.setContentSize(NSSize(width: 980, height: 660))
                window.contentView?.layoutSubtreeIfNeeded()
            }
            #endif
            // SwiftUI needs a run-loop turn to settle after an AppKit resize.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    NSApp.terminate(nil)
                    return
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                if let data = bitmap.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                }
                NSApp.terminate(nil)
            }
        }
    }
}

@MainActor extension AppModel {
    func loadDemo() {
        sites = [
            Site(name: "Production", host: "web-01.example.com", user: "deploy"),
            Site(name: "Staging", host: "staging.example.com"),
            Site(name: "Backup", host: "backup.example.com")
        ]
        diskUsage = DiskUsage(total: 25_000_000_000, used: 18_000_000_000, available: 7_000_000_000)
        diskStatus = .available
        selectedSiteID = sites[0].id
        currentPath = "/var/www/website"
        connected = true
        sites[0].workspace = ServerWorkspace(pinned: ["/var/www/website", "/var/log"], recent: ["/var/www/website", "/etc/nginx"])
        let names = ["assets", "config", "logs", "public", "index.html", "nginx.conf", ".env.production", "server.key"]
        entries = names.enumerated().map { index, name in
            RemoteEntry(
                name: name,
                path: currentPath + "/" + name,
                size: index < 4 ? 0 : Int64((12 - index) * 1024),
                modified: 1_789_776_120,
                mode: index < 4 ? "drwxr-xr-x" : "-rw-r--r--",
                kind: index < 4 ? .directory : .file
            )
        }
        #if DEBUG
        if CommandLine.arguments.contains("--demo-disk-unavailable") { diskUsage = nil; diskStatus = .unsupported }
        if CommandLine.arguments.contains("--demo-disk-full") { diskUsage = DiskUsage(total: 25_000_000_000, used: 25_000_000_000, available: 0) }
        if CommandLine.arguments.contains("--demo-long-name") { sites[0].name = "Production · Asia Shanghai · Application Server" }
        if CommandLine.arguments.contains("--demo-read-only") { setDemoReadOnly(true) }
        if CommandLine.arguments.contains("--demo-paths") { showPathSheet = true }
        if CommandLine.arguments.contains("--demo-disconnected") { connected = false; entries = []; currentPath = "" }
        #endif
        selection = [currentPath + "/index.html"]
        jobs = [
            FileJob(request: HelperRequest(method: "upload"), siteID: selectedSiteID, title: "上传 · release.zip", state: .running, detail: "release.zip · 124 MB / 200 MB", done: 124_000_000, total: 200_000_000),
            FileJob(request: HelperRequest(method: "download"), siteID: selectedSiteID, title: "下载 · access.log", state: .completed, detail: "完成 1 · 跳过 0 · 失败 0")
        ]
    }
}
