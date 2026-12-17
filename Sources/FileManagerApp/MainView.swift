import SwiftUI
import AppKit
import FileManagerCore

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State private var siteToRemove: Site?
    @State private var isDropTargeted = false
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1"
    }
    var body: some View {
        HStack(spacing:0) {
            sidebar.frame(width:218)
            Rectangle().fill(Palette.line).frame(width:1)
            VStack(spacing:0) {
                header
                navigation
                if model.demo { banner("布局演示 · 示例文件，不会连接服务器",icon:"eye",warning:false) }
                if let error=model.error { banner(error,icon:"exclamationmark.triangle",warning:true) }
                if let notice=model.notice { banner(notice,icon:"info.circle",warning:false) }
                fileArea
                if model.showTransfers { transfers }
                footer
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .background(Palette.canvas).tint(Palette.accent).frame(minWidth:980,minHeight:660)
        .sheet(isPresented:$model.showConnectionSheet) {
            ConnectionSheet(site:model.editingSite ?? Site()).environmentObject(model)
        }
        .sheet(isPresented:$model.showPathSheet) { PathSheet(path:model.currentPath).environmentObject(model) }
        .alert("移除服务器配置？", isPresented: Binding(get: { siteToRemove != nil }, set: { if !$0 { siteToRemove = nil } })) {
            Button("取消", role: .cancel) { siteToRemove = nil }
            Button("移除", role: .destructive) {
                if let site = siteToRemove { model.removeSite(site.id) }
                siteToRemove = nil
            }
        } message: {Text("只移除本机保存的站点，不会修改服务器上的文件。")}
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack { Text("Moorpath").font(.system(size:15,weight:.semibold)); Spacer() }
                .padding(.leading,76).padding(.top,15).padding(.bottom,32)
            Text("服务器").font(.system(size:11,weight:.semibold)).foregroundStyle(Palette.secondary)
                .padding(.horizontal,20).padding(.bottom,10)
            ScrollView {
                VStack(spacing:5) {
                    ForEach(model.sites) { site in
                        Button {model.chooseSite(site.id)} label: {
                            HStack(spacing:10) {
                                Image(systemName:"externaldrive.connected.to.line.below").font(.system(size:16))
                                Text(site.displayName).lineLimit(1)
                                Spacer(minLength:0)
                                if site.id == model.selectedSiteID && model.connected {
                                    Circle().fill(Palette.accent).frame(width:6,height:6)
                                }
                            }.padding(.horizontal,12).frame(height:36)
                                .contentShape(Rectangle())
                                .background(site.id == model.selectedSiteID ? Palette.selection : .clear,in:RoundedRectangle(cornerRadius:6))
                        }.buttonStyle(.plain)
                        .contextMenu {
                            Button("编辑") { model.editingSite = site; model.showConnectionSheet = true }
                            Button("移除…", role: .destructive) { siteToRemove = site }
                        }
                    }
                    if model.connected {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("固定目录").font(.caption.weight(.semibold))
                                Spacer()
                                Button { model.togglePin(model.currentPath) } label: {
                                    Image(systemName: model.workspace.pinned.contains(model.currentPath) ? "pin.slash" : "pin")
                                }.buttonStyle(.plain).help("固定 / 取消固定当前目录")
                            }.foregroundStyle(Palette.secondary)
                            ForEach(model.workspace.pinned, id: \.self) { path in
                                Button { model.navigate(path) } label: {
                                    Label(path, systemImage: "folder").font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                }.buttonStyle(.plain).disabled(model.busy).help(path)
                                .contextMenu { Button("取消固定") { model.togglePin(path) } }
                            }
                            if model.workspace.pinned.isEmpty {
                                Text("固定常用的网站、日志或备份目录")
                                    .font(.caption).foregroundStyle(Palette.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 24)
                    }
                    if model.sites.isEmpty {
                        Text("添加一台服务器，\n开始浏览远程文件。")
                            .font(.callout).foregroundStyle(Palette.secondary).frame(maxWidth:.infinity,alignment:.leading)
                            .padding(.horizontal,12).padding(.vertical,8)
                    }
                }.padding(.horizontal,10)
            }
            Spacer(minLength:24)
            HStack(spacing: 6) {
                Image(systemName: "leaf").foregroundStyle(Palette.accent)
                Text("Moorpath \(appVersion)")
            }
            .font(.caption).foregroundStyle(Palette.secondary)
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider().padding(.horizontal,14)
            Button(action:model.newSite) {Label("添加服务器",systemImage:"plus").frame(maxWidth:.infinity,alignment:.leading)}
                .buttonStyle(.plain).padding(20).disabled(model.storeUnavailable)
        }.background(Palette.sidebar)
    }

    private var header: some View {
        HStack(alignment:.center,spacing:12) {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:10) {
                    Text(model.selectedSite?.displayName ?? "远程文件").font(.system(size:24,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    if model.connected {
                        Label(model.demo ? "演示" : "已连接",systemImage:"circle.fill")
                            .font(.caption).foregroundStyle(Palette.accent)
                    } else if model.isConnecting {
                        ProgressView().controlSize(.small)
                        Text("正在连接…").font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
                Text(model.selectedSite?.destination ?? "安全连接你的服务器")
                    .font(.system(size:13)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            if model.connected {
                if model.sessionReadOnly {
                    Label("只读", systemImage: "lock").font(.caption).foregroundStyle(Palette.accent)
                        .help("仅可浏览和下载；如需修改文件，请在服务器设置中取消只读并重连。")
                }
                diskCapacity
            }
            if model.selectedSite != nil {
                Button { model.connected || model.isConnecting ? model.confirmDisconnect() : model.connect() } label: {
                    Label(model.connected ? "断开" : model.isConnecting ? "取消" : "连接",
                          systemImage:model.connected || model.isConnecting ? "eject" : "bolt.horizontal")
                }.buttonStyle(.bordered)
                Menu {
                    Button("编辑服务器…",action:model.editSite)
                    Button("移除服务器…",role:.destructive) { siteToRemove = model.selectedSite }
                } label: {Image(systemName:"ellipsis")}.menuStyle(.borderlessButton).frame(width:22)
            }
        }.padding(.horizontal,24).padding(.top,20).padding(.bottom,18).background(Palette.toolbar)
    }

    private var diskCapacity: some View {
        let usage = model.diskUsage
        let color: Color = usage?.level == 2 ? .red : usage?.level == 1 ? .orange : Palette.accent
        let reason: String = switch model.diskStatus {
        case "unsupported": "服务器未提供磁盘容量查询"
        case "timeout": "容量查询超时，重连后重试"
        default: "暂时无法读取磁盘容量"
        }
        let description = usage?.detail ?? reason
        return VStack(alignment:.trailing,spacing:7) {
            GeometryReader { geometry in
                ZStack(alignment:.leading) {
                    Capsule().fill(Palette.line)
                    Capsule().fill(color).frame(width:geometry.size.width * (usage?.fraction ?? 0))
                }
            }.frame(height:4).accessibilityHidden(true)
            Text(usage?.label ?? "— / —")
                .font(.system(size:11)).monospacedDigit().foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }.frame(width:150).padding(.trailing,8)
            .help("当前目录所在磁盘 · " + model.currentPath + "\n" + description + "\n容量为最近快照；刷新目录或任务结束后更新。")
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("当前目录所在磁盘容量")
            .accessibilityValue(description)
    }

    private var navigation: some View {
        HStack(spacing:8) {
            iconButton("chevron.left",help:"后退",disabled:!model.canGoBack,action:model.goBack)
            iconButton("chevron.right",help:"前进",disabled:!model.canGoForward,action:model.goForward)
            iconButton("arrow.up",help:"上级目录 ⌘↑",disabled:!model.connected || model.busy || model.currentPath=="/",action:model.goUp)
            Button {model.showPathSheet=true} label: {
                HStack(spacing:7) {
                    Image(systemName:"folder").foregroundStyle(Palette.secondary)
                    Text(model.currentPath.isEmpty ? "尚未连接" : model.currentPath)
                        .font(.system(size:12,design:.monospaced)).lineLimit(1).truncationMode(.head)
                    Spacer(minLength:0)
                }.padding(.horizontal,8).frame(height:30)
            }.buttonStyle(.plain).disabled(!model.connected || model.busy).help("前往目录 ⌘K")
            iconButton("arrow.clockwise",help:"刷新 ⌘R",disabled:!model.connected || model.busy,action:model.refresh)
            Divider().frame(height:18).padding(.horizontal,4)
            Button(action:model.uploadPanel) {Label("上传",systemImage:"arrow.up.doc")}.disabled(!model.canUpload)
            Button(action:model.downloadSelection) {Label("下载",systemImage:"arrow.down.doc")}.disabled(!model.canQueueTransfer || model.selection.isEmpty)
            Menu {
                Button("新建文件夹…") {model.createItem(directory:true)}
                Button("新建空文件…") {model.createItem(directory:false)}
            } label: {Image(systemName:"plus")}.disabled(!model.canOperate)
            Menu {Toggle("显示隐藏文件",isOn:$model.showHidden)} label: {Image(systemName:"line.3.horizontal.decrease")}
                .menuStyle(.borderlessButton).frame(width:22).help("列表选项")
        }.buttonStyle(.bordered).controlSize(.regular).padding(.horizontal,20).padding(.vertical,10)
            .overlay(alignment:.bottom) {Rectangle().fill(Palette.line).frame(height:1)}
    }

    private var fileArea: some View {
        VStack(spacing:0) {
            if model.connected {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(Palette.secondary)
                    TextField("筛选当前目录",text:$model.filter).textFieldStyle(.plain)
                    if !model.filter.isEmpty {Button {model.filter=""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                    Spacer()
                    if let context = ServerSafety.context(for: model.currentPath) {
                        Image(systemName: "info.circle").foregroundStyle(Palette.secondary)
                            .help(context).accessibilityLabel(context)
                    }
                    if model.isListing || model.isQuickOperating {ProgressView().controlSize(.small)}
                }.font(.system(size:12)).padding(.horizontal,24).padding(.vertical,10)
                Table(model.visibleEntries,selection:$model.selection,sortOrder:$model.sortOrder) {
                    TableColumn("名称",value:\.name) {entry in
                        HStack(spacing:10) {
                            Image(systemName:entry.icon).font(.system(size:17)).frame(width:22)
                                .foregroundStyle(entry.isDirectory ? Palette.folder : Palette.secondary)
                            Text(entry.name).lineLimit(1).truncationMode(.middle)
                            if entry.isLink, let target = entry.target, !target.isEmpty {
                                Text("→ \(target)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Palette.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                                    .help("指向 \(target)")
                            }
                            if !entry.isDirectory && ServerSafety.sensitive(entry.path) {
                                Image(systemName: "key.horizontal").font(.caption).foregroundStyle(Palette.secondary)
                                    .help("可能是密钥或凭据文件")
                                    .accessibilityLabel("可能包含敏感信息")
                            }
                        }.padding(.vertical,7)
                    }.width(min:200,ideal:340)
                    TableColumn("大小",value:\.size) {entry in
                        Text(entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount:entry.size,countStyle:.file))
                            .foregroundStyle(Palette.secondary).monospacedDigit()
                    }.width(min:65,ideal:78,max:100)
                    TableColumn("修改时间",value:\.modified) {entry in
                        Text(Date(timeIntervalSince1970:TimeInterval(entry.modified)),format:.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
                            .foregroundStyle(Palette.secondary).font(.system(size:12)).monospacedDigit()
                    }.width(min:128,ideal:142,max:162)
                    TableColumn("权限") {entry in
                        Text(entry.mode).font(.system(size:11,design:.monospaced)).foregroundStyle(Palette.secondary)
                    }.width(min:94,ideal:102,max:116)
                }
                .dropDestination(for:URL.self) { urls,_ in
                    guard model.canUpload else {return false}; model.upload(urls);return true
                } isTargeted: { targeted in
                    isDropTargeted = targeted && model.canUpload
                }
                .tableStyle(.inset(alternatesRowBackgrounds:false))
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType:String.self) { ids in
                    if ids.isEmpty {
                        Button("新建文件夹…") {model.createItem(directory:true)}.disabled(!model.canOperate)
                        Button("新建空文件…") {model.createItem(directory:false)}.disabled(!model.canOperate)
                        Button("上传…", action: model.uploadPanel).disabled(!model.canUpload)
                        Divider()
                        Button("刷新", action: model.refresh).disabled(!model.connected || model.busy)
                    } else if let entry=model.visibleEntries.first(where:{ids.contains($0.id)}) {
                        if ids.count == 1 && entry.isDirectory {Button("打开目录") {model.open(entry)}}
                        if ids.count == 1 && entry.isLink {Button("打开链接目标") {model.open(entry)}}
                        Button("下载…") {model.selection=ids;model.downloadSelection()}.disabled(!model.canQueueTransfer)
                        Button("重命名…") {model.selection=ids;model.renameSelection()}.disabled(!model.canOperate || ids.count != 1)
                        Button("复制到…") {model.selection=ids;model.relocateSelection(copy:true)}.disabled(!model.canOperate)
                        Button("移动到…") {model.selection=ids;model.relocateSelection(copy:false)}.disabled(!model.canOperate)
                        Button("属性与权限…") {model.selection=ids;model.attributes()}.disabled(!model.canInspect || ids.count != 1)
                        Divider()
                        Button("永久删除…",role:.destructive) {model.selection=ids;model.deleteSelection()}.disabled(!model.canOperate)
                        Button("复制绝对路径") {model.selection=ids;model.copyPaths()}
                        if entry.isDirectory && ids.count == 1 {
                            Button(model.workspace.pinned.contains(entry.path) ? "取消固定目录" : "固定目录") {model.togglePin(entry.path)}
                        }
                    }
                } primaryAction: { ids in
                    if let entry=model.visibleEntries.first(where:{ids.contains($0.id)}) {model.open(entry)}
                }
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .background(Palette.selection.opacity(0.35).clipShape(RoundedRectangle(cornerRadius: 10)))
                            .overlay(alignment: .bottom) {
                                Label("松开即可上传到当前目录", systemImage: "arrow.up.doc")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(.regularMaterial, in: Capsule())
                                    .padding(.bottom, 16)
                            }
                            .padding(8)
                            .allowsHitTesting(false)
                    } else if model.visibleEntries.isEmpty && !model.busy {
                        VStack(spacing:10) {
                            Image(systemName:"folder").font(.system(size:32)).foregroundStyle(Palette.folder)
                            Text(model.filter.isEmpty ? "这个目录是空的" : "没有匹配的文件").foregroundStyle(.secondary)
                        }.allowsHitTesting(false)
                    }
                }
            } else {
                VStack(spacing:18) {
                    ZStack {
                        RoundedRectangle(cornerRadius:20).fill(Palette.selection).frame(width:76,height:76)
                        Image(systemName:"folder.badge.gearshape").font(.system(size:32,weight:.light)).foregroundStyle(Palette.accent)
                    }
                    Text(model.isConnecting ? "正在建立连接" : model.selectedSite == nil ? "在 Mac 上管理你的远程服务器文件" : "准备连接 \(model.selectedSite!.displayName)")
                        .font(.system(size:20,weight:.medium))
                    Text(model.isConnecting ? "如有需要，请在弹出的 SSH 窗口中完成密码或密钥验证。" : "使用现有 SSH 配置、密钥或密码连接。")
                        .font(.system(size:13)).foregroundStyle(Palette.secondary)
                    if !model.isConnecting {
                        Button(model.selectedSite == nil ? "添加服务器" : "连接服务器") {
                            model.selectedSite == nil ? model.newSite() : model.connect()
                        }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.storeUnavailable)
                    } else {ProgressView().controlSize(.small)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private var transfers: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("传输任务").font(.system(size:13,weight:.semibold))
                if model.demo {Text("示例").font(.caption).foregroundStyle(Palette.secondary)}
                Spacer()
                Button {model.showTransfers=false} label:{Image(systemName:"chevron.down")}.buttonStyle(.plain).help("收起传输区域")
            }
            Group {
                HStack {
                    Picker("同名项目",selection:$model.conflictPolicy) {
                        Text("保留两者").tag("keepBoth")
                        Text("跳过").tag("skip")
                        Text("替换文件、合并目录").tag("replace")
                    }.frame(width:300)
                    Spacer()
                    Button("清除已结束",action:model.clearFinishedJobs)
                }
                if model.jobs.isEmpty {
                    Text("拖入本地文件或点击上传；在文件列表中选择项目下载。")
                        .font(.caption).foregroundStyle(Palette.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing:10) {
                            ForEach(model.jobs) { job in
                                HStack(spacing:12) {
                                    Image(systemName:job.state == "completed" ? "checkmark.circle" : "arrow.up.arrow.down.circle").foregroundStyle(Palette.accent)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(job.title).font(.system(size:12)).lineLimit(1)
                                        Text(job.stateLabel + " · " + job.detail).font(.system(size:10)).foregroundStyle(Palette.secondary).lineLimit(1)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    if job.state == "running" || job.state == "cancelling" {
                                        if job.total > 0 {
                                            VStack(spacing:3) {
                                                ProgressView(value:min(Double(job.done)/Double(job.total),1))
                                                Text(ByteCountFormatter.string(fromByteCount:job.done,countStyle:.file) + " / " + ByteCountFormatter.string(fromByteCount:job.total,countStyle:.file))
                                                    .font(.system(size:10)).foregroundStyle(Palette.secondary)
                                            }.frame(width:110)
                                        }
                                        else {ProgressView().controlSize(.small)}
                                        Button("取消") {model.cancelJob(job.id)}.disabled(job.state == "cancelling")
                                    } else if job.state == "queued" {Button("取消") {model.cancelJob(job.id)}}
                                    else if job.canRetry {Button("重试") {model.retryJob(job.id)}.disabled(!model.canInspect || !ServerSafety.allows(job.request.method, readOnly: model.sessionReadOnly) || job.siteID != model.selectedSiteID)}
                                    let stage = model.stagingKind(for: job.id)
                                    if stage != .none {
                                        Button("清理临时文件") { model.cleanupStaging(job.id) }
                                            .disabled(stage == .remote && (!model.canOperate || job.siteID != model.selectedSiteID))
                                    }
                                    Button("详情") {model.showJobDetails(job.id)}
                                }
                            }
                        }
                    }.frame(height:112)
                }
            }
        }.padding(.horizontal,24).padding(.vertical,18).background(Palette.toolbar)
            .overlay(alignment:.top) {Rectangle().fill(Palette.line).frame(height:1)}
    }
    private var footer: some View {
        HStack(spacing:12) {
            Text(model.connected ? "\(model.visibleEntries.count) 个项目" : "未连接")
            if !model.selection.isEmpty { Text("已选择 \(model.selection.count) 个") }
            Spacer()
            Text(model.demo ? "演示模式" : model.sessionReadOnly ? "SFTP · 只读连接" : "SFTP · " + model.policyLabel)
            if !model.showTransfers {
                Button {model.showTransfers=true} label:{Label("传输任务",systemImage:"chevron.up")}.buttonStyle(.plain)
            }
        }.font(.system(size:11)).foregroundStyle(Palette.secondary).padding(.horizontal,24).frame(height:34)
            .background(Palette.canvas).overlay(alignment:.top) {Rectangle().fill(Palette.line).frame(height:1)}
    }
    private func iconButton(_ icon:String,help:String,disabled:Bool,action:@escaping ()->Void)->some View {
        Button(action:action) {Image(systemName:icon).frame(width:16,height:18)}.disabled(disabled).help(help).accessibilityLabel(help)
    }
    private func banner(_ text:String,icon:String,warning:Bool)->some View {
        HStack(alignment:.top,spacing:8) {
            Image(systemName:icon).foregroundStyle(warning ? Color.orange : Palette.accent)
            Text(text).font(.system(size:12)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            if warning, let diagnostic = model.errorDiagnostic, !diagnostic.isEmpty {
                Button("查看详情") { showDiagnosticAlert(diagnostic) }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            if warning, (model.storeUnavailable || model.recoveryUnavailable) {
                Button("打开配置目录") { model.revealSupportFolder() }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            Button {
                if warning { model.error = nil; model.errorDiagnostic = nil }
                else { model.notice = nil }
            } label:{Image(systemName:"xmark")}
                .buttonStyle(.plain).disabled(model.demo && model.notice == nil && !warning)
        }.padding(.horizontal,24).padding(.vertical,10).background(Palette.selection.opacity(0.65))
    }

    private func showDiagnosticAlert(_ diagnostic: String) {
        let alert = NSAlert()
        alert.messageText = "连接诊断详情"
        alert.informativeText = "以下为 SSH 返回的原始诊断信息："
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 220))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = diagnostic
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "关闭")
        alert.addButton(withTitle: "复制")
        if alert.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(diagnostic, forType: .string)
        }
    }
}

private struct PathSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var path: String
    @FocusState private var focused: Bool
    private func go(_ destination: String) { model.navigate(destination); dismiss() }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("前往目录").font(.title3.weight(.semibold))
            TextField("远程路径", text: $path).textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit { if !path.isEmpty { go(path) } }
            Text("输入远程路径（支持 ~），或直接选择下方常用位置。")
                .font(.caption).foregroundStyle(Palette.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    locations("固定目录", paths: model.workspace.pinned)
                    locations("最近访问", paths: model.workspace.recent.filter { !model.workspace.pinned.contains($0) })
                    Text("常见位置").font(.caption.weight(.semibold)).foregroundStyle(Palette.secondary)
                    HStack {
                        Button("起始目录") { go(model.selectedSite?.initialPath ?? ".") }
                        Button("配置 /etc") { go("/etc") }
                        Button("日志 /var/log") { go("/var/log") }
                        Button("网站 /var/www") { go("/var/www") }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 260)
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if !model.workspace.recent.isEmpty {
                    Button("清除最近访问") { model.updateWorkspace { $0.recent = [] } }
                }
                Spacer()
                Button("前往") { go(path) }.keyboardShortcut(.defaultAction).disabled(path.isEmpty)
            }
        }.padding(24).frame(width: 540).background(Palette.canvas).onAppear { focused = true }
    }
    @ViewBuilder private func locations(_ title: String, paths: [String]) -> some View {
        if !paths.isEmpty {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Palette.secondary)
            ForEach(paths, id: \.self) { destination in
                Button { go(destination) } label: {
                    Text(destination).font(.system(size: 12, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).help(destination)
            }
        }
    }
}
