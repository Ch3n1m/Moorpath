# FileManager for macOS

轻量原生服务器文件管理器。当前版本 **1.0.0**，可通过系统 SSH 认证、管理远程文件，并上传下载文件和目录。

## 运行

本次构建产物位于 `build/FileManager.app`，可在 Finder 双击打开，或在项目目录执行：

```sh
open build/FileManager.app
```

本次提供 Universal DMG：`dist/FileManager-1.0.0-universal-local-unnotarized.dmg`，附带 `.sha256` 校验文件。已验证挂载、复制安装和启动。构建为 ad-hoc 签名，**没有 Developer ID 签名或 Apple 公证**；Intel 与 macOS 14 实机尚未验证。安装详见 [安装说明](docs/INSTALL.zh-CN.md)。

1. 点击“添加服务器”，输入 IP、域名、`user@host` 或已有的 SSH 配置别名。
2. 用户名和端口可留空，继承 SSH 配置；无配置时由 OpenSSH 使用当前本机用户名和默认端口。端口请使用独立字段，不写成 `host:port`。
3. 默认使用已有 SSH 配置/agent。可展开“身份与起始目录”，选择身份文件或发现 `~/.ssh` 中常见名称的候选路径。应用不打开私钥文件内容。
4. “保存并连接”后，如需要，会打开独立的原生 SSH 身份验证窗口。首次连接须确认服务器指纹；主机密钥变化会阻断连接。
5. 双击目录进入，使用路径栏跳转、上级/前进/后退、刷新、当前目录筛选。菜单可显示隐藏文件。
6. 点击上传或将 Finder 文件/文件夹拖进文件列表；选择远程项目后点击下载，使用系统对话框选择本地目录。双击普通文件也会打开下载对话框。
7. 右键菜单提供重命名、复制到、移动到、属性与权限、永久删除；工具栏加号可新建文件夹和空文件，“文件操作”菜单提供相同入口。
8. 任务区选择同名处理策略，默认“保留两者”。策略在入队时固定。“替换文件、合并目录”会保留目标目录中来源没有的项目；类型冲突和链接不会被覆盖。
9. 任务详情可查看最近 200 条结果，导出完整报告。失败/取消后可手动重试，重试从头开始；请先检查已完成项目，保留两者策略可能生成额外副本。

外观在 View /“显示”菜单中选择“跟随系统 / 浅色 / 深色”。界面采用 A 的结构与减淡的 C 配色；文件列表的选中态仍遵循系统控件焦点规则。

服务器标题右侧显示当前目录所在磁盘的容量条和“已用 / 总量”（如 `18 GB / 25 GB`）。悬停可查看当前账号可用空间；连接、目录刷新和任务结束后更新。服务器须支持 SFTP `statvfs@openssh.com` 扩展；不支持或无法查询时显示 `— / —`。此数值不是服务器所有磁盘之和，也不代表用户配额。

设计约束见 [DESIGN.md](DESIGN.md)。名称与未来特色功能仍处于提案阶段，见 [2026-09 产品方向调研](research/PRODUCT_DIRECTION_2026-09.md)。本轮容量功能验收见 [容量验收](research/DISK_CAPACITY_ACCEPTANCE.md)；上述旧版 DMG 不包含此新增功能，请运行本地重新构建的 `.app`。

## 当前边界

- 一个活动站点连接；切换站点会断开前一个。书签配置本身可保存多台服务器。
- 一个执行任务、最多 100 个待执行/执行中任务。执行期间可继续添加上传下载，目录导航和其他文件修改暂时锁定；暂不增加第二条 SSH 连接。
- 文件、目录可双向递归传输；服务器内复制通过本机内存流转。移动/重命名不会覆盖已有目标，跨文件系统移动失败时不会自动复制再删除。
- 传输进度显示当前文件字节数；目录按项累计完成/跳过/失败，不预扫描整个目录计算总字节。单任务最多 100,000 项、128 层。
- 删除为永久删除，包含明确确认。取消只停止剩余操作，不回滚已完成项目；取消后 I/O 若持续阻塞 3 秒，会关闭连接以停止任务。
- 同目录随机临时文件先完成写入、大小/来源变化检查和关闭，再提交。远程覆盖要求 `posix-rename@openssh.com`；不支持时保持原文件并报告失败，可改为保留两者。新文件优先通过 hardlink 扩展防止并发覆盖，无该扩展时依赖标准 SFTP v3 RENAME 的不覆盖语义。
- 下载通过 Go `os.Root` 限定本地访问范围。已有链接/特殊文件拒绝替换；上传下载和复制遇到链接/特殊文件会跳过并报告。删除链接只删链接本身。
- 目录任务不是事务，部分成功会保留；连接中断可能留下 `.filemanager-<随机值>.part`，不会把它冒充完整目标，清理未确认时报告临时路径。临时文件归属在写入前后持久记录，重连原站点后可选择检查并清理；不按名称扫描或盲删远程目录。无法确认归属时保留记录供人工核对。
- 只处理有效 UTF-8 文件名，无法无损表示的名称会跳过并提示；不将替换字符后的名称用于写操作。新建文件和目录复制普通权限位；合并已有目录不改其权限。不复制 ACL、xattr、所有者、特殊权限或时间戳。
- 尚未实现预览、编辑器、续传、双向同步、废纸篓。
- 不保存密码；不实现 Keychain 自动回填。多提示 keyboard-interactive MFA 和单级 ProxyJump 已通过受控测试；企业定制认证和复杂跳板仍需按环境验证。
- 服务器需启用 SFTP。不能把仅 SSH 成功视为文件服务可用。
- 列目录在后台进行，协议库目前收集整个目录后返回；界面最多展示 10,000 项并明确提示。未实现流式分页。
- 不自动跟随符号链接。可在路径栏明确输入目标目录。
- 私钥文件由系统 OpenSSH 使用，或由 ssh-agent 代签名；应用及 Go helper 只传递路径。
- 用户自己的 SSH 配置仍可能包含 ProxyCommand、Match exec 等行为，按系统 OpenSSH 语义执行；应用不导入远程提供的配置。
- 本地集成测试使用自动化 Askpass fixture 验证 SSH 提示链路，尚未通过真实远程服务器手动验收原生密码/指纹弹窗的完整交互。

任务与逐项报告保存在 `~/Library/Application Support/FileManager/Tasks/`（目录 0700、文件 0600），不包含认证秘密。重启后恢复任务供核对，写操作不会自动重放。界面保留最近 200 条结果，重启后保留最近 20 条摘要，完整报告可导出。“清除已结束”只移除没有遗留临时记录的任务。活动队列最多 100 条，历史最多 500 条。

睡眠会停止连接并记录未确认任务；唤醒后显式重连。任务记录损坏时保留原文件并暂停写操作。若站点配置已改变，旧任务的重试/清理会被阻止，避免操作另一台服务器。

站点信息保存在 `~/Library/Application Support/FileManager/sites.json`，权限为 0600。未知版本/损坏文件会保留并阻止覆盖。该文件不保存密码，但包含服务器地址与身份路径，请按个人配置保管。

## 构建

需要 Xcode/Swift（Swift tools 5.9+）和 Go 1.25+。本次验证环境为 Swift 6.3.2 / Xcode 26.5 / Go 1.27.1。

```sh
scripts/build.sh          # debug .app
scripts/build.sh release universal  # 双架构优化构建
scripts/release.sh        # 从干净 Git 工作树生成 DMG
```

脚本优先使用项目 `.tools/go/bin/go`，其次使用 PATH 中的 Go，也可通过 `GO_BINARY` 指定绝对路径。首次 Go 构建需要下载公开依赖。缓存位于项目 `.cache`，不提交版本管理；最终 `.app` 内含 helper，终端用户无需安装 Go。

不要直接用 `swift run` 作为完整应用的运行方式：连接需要 `.app/Contents/Helpers` 中的配套二进制。Xcode 可打开 Package.swift 查看和编辑代码，运行完整应用仍以打包脚本为准。

## 测试与界面验视

```sh
scripts/test.sh
scripts/test-integration.sh
scripts/test-performance.sh
```

基础测试：Swift 数据模型、参数验证、站点保存、身份路径发现；Go SSH 参数、协议读目录、文件操作、冲突与原子提交、取消/断线保护、本地目录限制、来源变化、退出清理与 race detector。

集成测试：真实 `/usr/bin/ssh` 连接回环地址上的临时测试服务，覆盖普通密钥、密码、独立 agent、加密私钥、多提示 MFA/拒绝、ProxyJump、系统 OpenSSH SFTP、首次指纹接受/拒绝、主机密钥变化和 SFTP 未启用。每种成功认证后均执行文件/目录上传下载及 CRUD，通过 SHA-256 比较内容；密钥场景另外验证 JSON 控制协议的带外取消。服务仅接受 SFTP 子系统，不提供 shell/exec。测试密钥/配置都在临时目录，不需要也不修改真实站点配置。此脚本需要允许绑定本机回环端口。

显式演示模式仅用于布局检查，不保存站点、不连接网络，示例文件和任务带有“演示”标记：

```sh
open -n build/FileManager.app --args --demo --light
open -n build/FileManager.app --args --demo --dark
```

当前窗口自身渲染图：`design/implemented/release/light-compact.png`、`design/implemented/release/dark.png`；它们是已实现 SwiftUI 界面的演示数据截图，不是前期 ImageGen 概念图。

## 工程组织

- `Sources/FileManagerCore`：站点、文件条目、请求响应模型与本地保存。
- `Sources/FileManagerApp`：SwiftUI 界面、连接状态和 helper 生命周期。
- `Sources/FileManagerAskpass`：原生 SSH 认证窗口；秘密只经专用 stdout 返回系统 SSH。
- `helper`：Go + pkg/sftp；stdin/stdout 上的逐行 JSON 控制协议；其子进程的独立管道承载 SFTP 数据。
- `Resources/Licenses`：随包分发的第三方许可证。

开发阶段与验收见 [IMPLEMENTATION.md](IMPLEMENTATION.md)，设计和开源调研见 [research/OPEN_SOURCE_RESEARCH.md](research/OPEN_SOURCE_RESEARCH.md)。

发布与公证流水线见 [RELEASING.md](docs/RELEASING.md)，本次实测和未验证边界见 [1.0 验收记录](research/PHASE_3_ACCEPTANCE.md)。
