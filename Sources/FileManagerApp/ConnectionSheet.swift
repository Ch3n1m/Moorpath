import SwiftUI
import AppKit
import FileManagerCore

struct ConnectionSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var site: Site
    @State private var portText = ""
    @State private var error: String?
    @State private var candidates: [URL] = []
    @State private var showAdvanced = false
    var body: some View {
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:12) {
                Image(systemName:"externaldrive.connected.to.line.below").font(.system(size:28)).foregroundStyle(Palette.accent)
                VStack(alignment:.leading,spacing:4) {
                    Text(model.editingSite == nil ? "添加服务器" : "编辑服务器").font(.title2.weight(.semibold))
                    Text("通过 SSH 安全连接，使用 SFTP 浏览文件。") .foregroundStyle(.secondary)
                }
            }
            Form {
                TextField("名称",text:$site.name,prompt:Text("例如 Production"))
                TextField("服务器",text:$site.host,prompt:Text("IP、域名、user@host 或 SSH 别名"))
                TextField("用户名",text:$site.user,prompt:Text("留空继承 SSH 配置或本机用户名"))
                TextField("端口",text:$portText,prompt:Text("自动（SSH 配置 / 22）"))
                Toggle("只读连接（浏览和下载）", isOn: Binding(get: { site.readOnly == true }, set: { site.readOnly = $0 }))
                Text("适合只查看不修改的生产服务器，修改后需重新连接。")
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("身份与起始目录",isExpanded:$showAdvanced) {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            TextField("密钥文件",text:$site.identity,prompt:Text("自动使用 SSH 配置 / agent"))
                            Button("选择…",action:chooseIdentity)
                        }
                        HStack {
                            Button("扫描 ~/.ssh 密钥",action:discover)
                            if !candidates.isEmpty {
                                Menu("\(candidates.count) 个候选密钥") {
                                    ForEach(candidates,id:\.path) { url in Button(url.lastPathComponent) {site.identity=url.path} }
                                }
                            }
                        }
                        Text("仅记录密钥路径，由系统 OpenSSH 读取并验证。")
                            .font(.caption).foregroundStyle(.secondary)
                        TextField("起始目录",text:$site.initialPath,prompt:Text(".（服务器默认目录）"))
                    }.padding(.top,8)
                }
            }.textFieldStyle(.roundedBorder)
            Label("需要密码或私钥口令时，系统 SSH 会打开身份验证窗口。",systemImage:"lock.shield")
                .font(.callout).foregroundStyle(Palette.secondary)
            if let error { Text(error).foregroundStyle(.red).font(.callout).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("仅保存") { save(connect:false) }
                Button("保存并连接") { save(connect:true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width:540).background(Palette.canvas).tint(Palette.accent)
            .onAppear {
                portText = site.port.map(String.init) ?? ""
                showAdvanced = !site.identity.isEmpty || (!site.initialPath.isEmpty && site.initialPath != ".")
            }
    }
    private func save(connect:Bool) {
        do {
            let value = portText.trimmingCharacters(in:.whitespacesAndNewlines)
            if !value.isEmpty, Int(value)==nil { throw ValidationError.invalidPort }
            site.port = value.isEmpty ? nil : Int(value)
            try model.save(site,connectAfterSave:connect)
        } catch { self.error=error.localizedDescription }
    }
    private func chooseIdentity() {
        let panel=NSOpenPanel(); panel.canChooseDirectories=false; panel.allowsMultipleSelection=false
        panel.message="选择 SSH 私钥文件（仅记录路径）"
        panel.showsHiddenFiles=true
        panel.directoryURL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url=panel.url { site.identity=url.path }
    }
    private func discover() {
        do {
            candidates=try IdentityDiscovery.candidates(in:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh"))
            error=candidates.isEmpty ? "在 ~/.ssh 中未找到常见密钥文件，可手动选择。" : nil
        } catch { self.error="无法读取 ~/.ssh 目录，请手动选择密钥文件。" }
    }
}
