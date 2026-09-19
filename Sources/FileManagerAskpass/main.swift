import AppKit

// SSH invokes this executable directly. Secrets only leave on its dedicated stdout.
// This helper never opens an identity file or stores a credential.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let environment = ProcessInfo.processInfo.environment
let destination = environment["FM_AUTH_DESTINATION"] ?? "服务器"
let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
guard !prompt.isEmpty else { exit(1) }
let confirm = environment["SSH_ASKPASS_PROMPT"] == "confirm" ||
    (prompt.contains("Are you sure you want to continue connecting") && prompt.contains("SHA256:"))
let alert = NSAlert()
alert.messageText = confirm ? "确认服务器身份" : "SSH 身份验证"
alert.informativeText = "目标：\(destination)\n\n\(String(prompt.prefix(6000)))"
alert.alertStyle = confirm ? .warning : .informational
var input: NSSecureTextField?
if confirm {
    alert.addButton(withTitle: "取消")
    alert.addButton(withTitle: "信任并连接")
} else {
    alert.addButton(withTitle: "继续")
    alert.addButton(withTitle: "取消")
    let field = NSSecureTextField(frame: NSRect(x:0,y:0,width:360,height:28))
    field.placeholderString = "密码、私钥口令或验证响应"
    alert.accessoryView = field
    input = field
}
app.activate(ignoringOtherApps: true)
alert.window.title = "FileManager · \(destination)"
if let input { alert.window.initialFirstResponder = input }
let result = alert.runModal()
if confirm {
    guard result == .alertSecondButtonReturn else { exit(1) }
    FileHandle.standardOutput.write(Data("yes\n".utf8))
} else {
    guard result == .alertFirstButtonReturn, let input else { exit(1) }
    let answer = input.stringValue
    guard !answer.contains("\n"), !answer.contains("\0") else { exit(1) }
    FileHandle.standardOutput.write(Data((answer + "\n").utf8))
    input.stringValue = ""
}
exit(0)
