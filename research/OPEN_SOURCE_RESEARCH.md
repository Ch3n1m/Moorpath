# 开源调研与架构简化建议

调研日期：2026-09-19。只做公共仓库、文档、关键源码与问题记录调研；未安装运行候选客户端，未构建应用，未连接服务器。以下区分来源事实与本项目的设计判断。

## 1. 结论

最值得参考的完整产品是 Cyberduck、Nimble Commander 和 electerm；最可能直接减少本项目工程量的是 pkg/sftp。rclone 可证明“外部 SSH + SFTP”路线有实际应用，但不适合未经适配就作为本产品核心。Citadel 有原生 Swift 优势，但当前公开入口不是可直接接系统 SSH 管道的替代品。

建议将阶段 0 的优先验证路线调整为：

**SwiftUI/AppKit → 随应用打包的 Go 文件传输 helper → pkg/sftp.NewClientPipe → 系统 /usr/bin/ssh → 服务器 SFTP。**

这是待技术验证的优先候选，不是已采用的依赖。重点是复用协议实现，不是 fork 一个完整文件管理器。私钥仍只由系统 OpenSSH/agent 使用，Go helper 不打开私钥文件。

## 2. 候选项目及参考价值

许可证与 pushed_at 为本次 GitHub 公共 API 查询快照；pushed_at 不是版本发布时间，也不能单独证明质量。六个仓库本次均未归档。

| 项目 | 仓库许可证 | 最近推送日期（UTC） | 可借鉴/复用 | 本项目不照搬的部分 |
| --- | --- | --- | --- | --- |
| [Cyberduck](https://github.com/iterate-ch/cyberduck) | GPL-3.0 | 2026-09-18 | 连接配置、冲突决策、操作与协议分层、失败反馈 | Java 及跨平台基础设施、多云适配体系、完整传输策略框架 |
| [Nimble Commander](https://github.com/mikekazakov/nimble-commander) | GPL-3.0 | 2026-09-16 | 原生文件表格、键盘操作、后台任务、清晰的操作状态 | 通用 VFS、终端、归档、管理员模式、全面双面板工作流 |
| [electerm](https://github.com/electerm/electerm) | MIT | 2026-09-19 | 站点管理、身份方式说明、SFTP 常见用户流程 | Electron、终端与远程桌面、多平台和大量集成 |
| [pkg/sftp](https://github.com/pkg/sftp) | BSD-2-Clause | 2026-07-22 | 最优先验证的独立 SFTP 协议库 | 不使用它所属生态的 SSH 密钥加载路径，不误以为它包办 GUI 认证 |
| [rclone](https://github.com/rclone/rclone) | MIT | 2026-09-18 | 外部 SSH 实践、兼容选项、故障案例 | 整套同步/挂载/多后端引擎、默认远程 shell 探测 |
| [Citadel](https://github.com/orlandos-nl/Citadel) | MIT | 2026-06-12 | Swift SFTP API 设计、协议消息组织 | 为了保持纯 Swift 而承接一套传输适配和维护工作 |

GPL 项目本轮作为行为与结构参考，不复制源码或资源到产品。若未来决定复用其代码，应先确定本产品许可和分发方式，并按具体许可核对义务。MIT/BSD 候选也需保留适用声明，不能把“开源”理解为无需检查依赖。当前没有引入任何第三方代码。

### 2.1 Cyberduck：学习用户决策，不复制整个产品规模

其文档明确区分覆盖、跳过、重命名和续传，以及浏览连接和额外传输连接。SFTP 文档还说明 SSH 配置兼容范围。[传输文档](https://docs.cyberduck.io/cyberduck/transfer/)、[SFTP 文档](https://docs.cyberduck.io/protocols/sftp/)

对本项目的判断：用户需要的是看懂“正在传什么、冲突怎么办、失败了什么”，首版用一个底部队列和统一冲突弹窗即可。不要因为参考项目支持多种策略，就给每个站点暴露大量并发与传输高级开关。

源码抽查定位到 ssh 模块的 SFTPSession、SFTPUploadFeature，以及 SFTPDeleteFeatureTest、SFTPExceptionMappingServiceTest 等测试入口。可学习按操作组织测试场景，而不是只测试连接成功。SFTPUploadFeature 依赖 DefaultUploadFeature 和 TransferStatus，不能把一个小文件的行数当成可独立移植的成本。[源码入口](https://github.com/iterate-ch/cyberduck/tree/03053e876ef9b5bb093cce2f4637eed988a37002/ssh/src)

### 2.2 Nimble Commander：学习原生文件操作的细节

项目重点是 macOS 双面板、键盘导航和性能，源目录包含独立 Operations 模块。[仓库](https://github.com/mikekazakov/nimble-commander)、[用户手册](https://github.com/mikekazakov/nimble-commander/blob/main/Docs/Help.md)

对本项目的判断：借鉴稳定列宽、多选和焦点、键盘到菜单的一致映射、后台任务与前台导航分离。每个菜单动作都应能判断“当前目标服务器、路径、所选文件”。暂不引入它的完整 VFS 或本地文件管理器职责；我们只需要一组明确的远程文件操作接口。

优先验证 AppKit NSTableView 是否比纯 SwiftUI 表格更容易完成多选、排序、键盘和拖放。仅在表格区域使用 AppKit 即可，不因一个控件换掉整个原生 UI 方案。

### 2.3 electerm：学习站点体验，警惕范围扩张

项目同时覆盖 SSH/SFTP、终端及多个远程访问协议，README 列出密码、公钥、agent、证书和 OTP 等认证形式。[仓库与 README](https://github.com/electerm/electerm)

对本项目的判断：身份来源要可见、错误要能定位到主机或认证步骤。但本项目不需要终端标签系统、同步账号、AI 助手、远程桌面或主题编辑器。MIT 许可让代码复用成为可能，不代表 JavaScript/Electron 代码移植到 Swift 的成本值得。

## 3. 真正值得复用的部分

### 3.1 pkg/sftp：优先验证，不从零写协议

已抽查固定版本源码：`fc82c354c0d87349411e30a08bef297c9f132105`。

- NewClientPipe 接受 Reader 与 WriteCloser，代码注释明确支持系统 SSH 子进程。
- UseConcurrentWrites 的注释说明失败后可能出现已写长度与实际连续数据不一致。
- ReadDirContext 汇总结果返回，不是向 UI 逐页回调。
- PosixRename 提供 OpenSSH 对应扩展的调用接口。

来源：[client.go](https://github.com/pkg/sftp/blob/fc82c354c0d87349411e30a08bef297c9f132105/client.go)、[许可证](https://github.com/pkg/sftp/blob/fc82c354c0d87349411e30a08bef297c9f132105/LICENSE)。

可省去协议包编解码、请求编号匹配及许多基础文件 API 的工作；仍需自行完成站点管理、主机信任、Askpass、Keychain、helper 生命周期、任务调度、原子提交策略和用户界面。不能把“库能传文件”当成产品已经完成。

建议只打包一个按需启动的 Go 文件服务 helper；不启动监听 HTTP 端口、不安装系统 daemon、不要求用户安装 Go。Swift 与 helper 使用受限的本地管道交换带请求 ID 的控制消息和进度事件；文件数据在 helper 内流式处理，不转成 JSON/base64 穿过 UI。认证辅助程序是另一项必要职责，其安全桥接按原规划验证。

helper 的停止、崩溃、SSH 退出码、stderr 排空和挂起读写都必须由适配层处理。NewClientPipe 不代管外部 ssh 子进程，不能只调用库的 Close 就假定没有残留进程。

引入 Go 的明确成本：多一个构建工具链、一个签名二进制、跨进程错误映射和进度/取消协议，以及额外运行时体积。要与纯 Swift 方案比较实际内存、包体、代码量和维护负担，不能仅凭语言标签认定轻或重。

阶段 0 接受条件：密码/agent/密钥三种认证均跑通；可可靠取消和关闭；浏览与大文件传输不阻塞 UI；helper 不打开私钥；体积和内存预算可接受。若成立，再正式锁定版本。

### 3.2 Citadel：不是现成的系统 SSH 管道适配器

抽查版本 `ae8562f895de06ccb86fdb1cbb65fd99c8976e12`：SFTPClient 的 channel 初始化入口为 fileprivate，管线设置包含 SSHChannelData 的包装/解包。公开示例从 SSHClient.openSFTP 开始。[SFTPClient.swift](https://github.com/orlandos-nl/Citadel/blob/ae8562f895de06ccb86fdb1cbb65fd99c8976e12/Sources/Citadel/SFTP/Client/SFTPClient.swift)、[README](https://github.com/orlandos-nl/Citadel)

结论是“直接接系统 SSH 管道需要适配”，不是“Swift 做不到”。可以与上游讨论可扩展的传输入口，但首版不要为了单语言而先维护协议层分支。也不能使用示例中的 acceptAnything 主机检查策略作为产品默认值。

### 3.3 rclone：借经验，不直接包一层 UI

官方支持外部 SSH，但该选项说明要求无密码询问；部分能力依赖远程 shell 和校验命令。[SFTP 文档中的 ssh 与 Shell access](https://rclone.org/sftp/)

对本项目的判断：这能支持路线可行性，却不能消除我们的 GUI 密码认证工作。完整引入 rclone 还需要限制无关行为和适配错误/任务模型；对于只有 SFTP 的原生应用，直接使用小范围协议库更容易掌握边界。不能假设开启几个选项就完整满足仅 SFTP 账号。

Rust 的 russh-sftp 也提供通用异步读写流入口，是技术备选；目前没有进一步完成代码与依赖核验，不与 Go 同时推进两套实现。[官方 API](https://docs.rs/russh-sftp/latest/russh_sftp/client/struct.SftpSession.html)

## 4. 从实际实现和历史问题中避坑

| 来源事实 | 对本项目的具体动作 |
| --- | --- |
| pkg/sftp 对并发写错误有明确注释；rclone 曾记录乱序写兼容问题 | 首版使用受控顺序写与临时文件，不以最终文件长度判定成功。历史问题作为测试素材，不声称最新版本仍有同一 bug |
| ReadDirContext 汇总目录项后返回 | 首版后台加载、取消、虚拟化渲染；不宣称库自带 UI 分页。仅当大目录指标不达标时寻找流式目录 API/上游增强 |
| rclone 的外部 SSH 有免交互前提 | 把 Askpass 的成功、取消、超时和多提示流程列为最早验证项 |
| Citadel 的 SFTP 与其 SSH channel 集成 | 不因“纯 Swift”就假定无需适配即可复用 |
| Cyberduck 区分不同冲突和连接策略 | 产品先提供跳过、替换、保留两份；连接数量保持内部有界，不做高级策略面板 |
| 既有 SSH 配置与 GUI 进程环境不总相同 | 验证从 Finder 启动时的 agent 与路径，不只验证终端启动 |

历史案例：[rclone #5806](https://github.com/rclone/rclone/issues/5806)。这类 issue 用于设计回归场景，不用于按问题数量判断项目质量。

保留原规划的重要约束：主机密钥变化阻断；密码不进入命令行与日志；目标冲突默认不覆盖；不支持安全替换时另存；递归操作不沿链接；断线后的写操作不盲目重试。减少工程量不能靠删掉这些边界。

## 5. 对原规划的简化提案

本节是调研后的建议修订，技术选型尚待阶段 0 实测；不声称已实现。

| 原先设想 | 建议简化 | 何时再扩展 |
| --- | --- | --- |
| 自行实现 SFTP 子集作为常见退路 | 优先验证 pkg/sftp 管道接口 | 现成库存在明确且无法解决的缺口 |
| 多个细分管理组件 | 源码先保持 UI、连接认证、文件传输、存储四个模块 | 某模块有独立复杂性时再拆分 |
| 每主机浏览通道 + 两个传输通道及 ControlMaster | 原型先单会话；首版从一个活动传输开始。需要浏览隔离时再惰性增加一条通道及最小连接复用 | 实测出现阻塞或吞吐瓶颈；密码重复询问时复用也是功能需求 |
| SQLite 保存任务与站点 | 站点用带版本字段、原子写入的 JSON；队列以内存为主，少量任务/临时文件归属写轻量日志 | 历史量、查询和崩溃恢复需求超出小文件范围 |
| 大目录实时分批 UI | 后台读取 + 明确加载状态 + 可取消 + 虚拟化展示 | 实测目录规模要求流式返回 |
| 首版做 copy-data 优化 | 保留同服务器复制，但先流式中转并说明成本；服务端扩展作为后续优化 | 大文件同服务器复制成为高频任务 |
| 所有能力都做自定义 UI | 采用系统菜单、文件对话框、Keychain、表格和常规窗口布局 | 只有实际体验差距才定制 |

JSON/轻量日志也需要保证原子更新并标记中断状态；“不建数据库”不等于忘记崩溃后的临时文件，也不允许自动重放覆盖/删除任务。

不为未来协议编写插件系统、不实现完整虚拟文件系统、不建立后台服务、不设计通用 RPC 框架、不提前做全量主题引擎。图片中的色板下一轮只选一个主方向，深浅模式可后续用少量语义颜色适配。

对排期的影响：现成协议库有机会减少自写协议的风险，但多语言 helper 也引入集成成本。本轮不据此下调 4–6 周估算；阶段 0 通过后再重新估算。

## 6. 界面参考与可落地规则

参考分为产品功能组织和视觉方向，未对闭源产品做二进制或源码分析。官方资料提供的是设计参考，不是本项目应复制的完整功能清单。

| 参考产品 | 官方依据 | 本项目采用的设计原则 |
| --- | --- | --- |
| [Transmit](https://panic.com/transmit/)（闭源） | 服务器组织、Places Bar、Activity View | 当前服务器与路径始终可见；常用目录快捷进入；传输状态与浏览同屏 |
| [ForkLift](https://binarynights.com/)（闭源） | Favorite Paths、Activity View、Transfers | 服务器和目录收藏有层次；任务区可展开；错误落到具体任务 |
| [Nimble Commander](https://magnumbytes.com/)（开源） | 键盘优先、经典文件列表 | 稳定表格、明确焦点、紧凑模式、菜单与快捷键一致 |
| [Cyberduck](https://cyberduck.io/)（开源） | 远程浏览和连接入口 | 首屏把连接和文件管理放在中心，少放与当前任务无关的信息 |

将这些原则转成首版规则：

1. 主窗口只有服务器侧栏、路径/操作栏、文件表格、可折叠传输队列四块，不做数据看板。
2. 文件名使用普通系统字体；路径、权限和字节数可用等宽字体。普通文本约 13–14 pt，核心操作不依赖悬停出现。
3. 普通模式行高约 32–36 pt，舒适模式约 38–40 pt；概念图不是精确像素规格。侧栏约 200–230 pt，可调整宽度。
4. 首屏保留名称、大小、修改时间；权限列可以在空间足够时显示或由用户开启，不挤压文件名。
5. 颜色主要用于选中、焦点、进度和错误。在线状态同时有文字，不靠绿点独自表达。
6. 所有不可用动作正确禁用。单击选择，双击目录进入；首版双击普通文件不自动下载执行或假装支持远程编辑。
7. 上传下载按钮必须清楚表达方向；开始传输后立即给出任务状态。分母未确定时用“正在扫描”，不显示假的百分比。
8. 删除放进菜单/右键菜单和系统风格确认框，不设醒目的常驻危险主按钮。
9. “筛选当前目录”不能写成“全局搜索”。没有完整搜索实现就不暗示服务器级搜索。
10. 原生键盘约定：Return 重命名、Cmd+上箭头进入上级、Cmd+下箭头进入所选目录、Cmd+Shift+G 跳转路径；删除快捷键仍须确认。与系统菜单及辅助功能一起验证。
11. 窄窗口先折叠次要列和非必要文字，不把桌面工具改成卡片流；支持系统深浅外观和减少动态效果设置。
12. 不复制参考产品商标、图标资产或完整像素布局；使用系统符号与本项目独立排布。

## 7. 三个设计候选

使用内置 image_gen，分别生成三张主窗口概念图，均为同一服务器、同一组八个文件、同一组两项传输任务，保证比较重点是视觉取向而非功能数量。完整提示词见 [IMAGEGEN_PROMPTS.md](../design/IMAGEGEN_PROMPTS.md)。

| 方案 | 视觉性格 | 适用倾向 | 取舍 |
| --- | --- | --- | --- |
| A 原生清爽（优先推荐） | 冷灰侧栏、白色表格、蓝色强调、标准控件感 | 想要像 macOS 自带工具一样直接上手 | 个性较克制，系统适配成本最低 |
| B 深色专业 | 石墨灰、青色强调、清晰路径/权限、紧凑布局 | 高频服务器管理，喜欢深色界面 | 更需关注小字和低亮度对比，不能只做深色而无浅色映射 |
| C 温和极简 | 暖白、鼠尾草绿、轻分隔、更舒适的行距 | 重视安静、轻松的日常使用感 | 同屏密度略低，暖色也要保持足够对比 |

三套的功能范围相同，选择 B 不意味增加终端，选择 C 不意味减少文件操作。也可以选择 A 的布局 + C 的颜色，不需要重新开一个技术架构分支。

图片验视：已确认三张都有完整主窗口、侧栏、八行列表、选中态和两项传输任务；没有加入终端或监控仪表。生成图的精确间距、权限字符和进度条比例只是示意，实施时按真实数据与控件校准；不作为像素级或可交互原型验收。

- [A 原生清爽](../design/A-native-clarity.png)
- [B 深色专业](../design/B-dark-precision.png)
- [C 温和极简](../design/C-warm-simplicity.png)

下一轮先选择视觉方向，再补该方向的连接窗口、首次主机信任、冲突处理及失败状态。当前不扩展成十几张不同页面，避免在核心风格未确定前投入重复设计。
