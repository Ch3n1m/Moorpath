# 技术与架构说明

Moorpath · 泊径是一款面向 macOS 14+ 的原生轻量 SFTP 文件管理器。核心设计目标是：**界面原生克制、不接触用户私钥与密码、传输与浏览互不阻塞**。

## 整体架构

```text
┌─────────────────────────────┐
│  FileManagerApp (SwiftUI)   │  窗口、文件列表、拖拽、传输队列
│  FileManagerCore (Swift)    │  模型、配置/任务持久化、纯逻辑工具
└──────────────┬──────────────┘
               │ stdin / stdout (非阻塞 GCD DispatchSource + 逐行 JSON)
               ▼
┌─────────────────────────────┐
│  filemanager-helper (Go)    │  pkg/sftp 并发流水线、目录列举、文件操作
└──────────────┬──────────────┘
               │ /usr/bin/ssh -s ... sftp (进程组隔离)
               ▼
┌─────────────────────────────┐
│  FileManagerAskpass (Swift) │  原生 SSH_ASKPASS 弹窗，口令仅输出到 stdout
└─────────────────────────────┘
```

### 模块划分

* `Sources/FileManagerCore`：数据模型（`Site`、`RemoteEntry`、`FileJob`、`DiskUsage` 等）、持久化（`SiteStore`、`JobStore`）、帧切分器（`LineFramer`）与纯逻辑工具（权限解析、目录过滤排序、路径解析）。
* `Sources/FileManagerApp`：SwiftUI 界面（`MainView`、`ConnectionSheet`）、状态管理（`AppModel`）、轻量/传输操作入口（`FileOperations`）及异步无锁跨进程桥接（`HelperBridge`）。
* `Sources/FileManagerAskpass`：供 OpenSSH `SSH_ASKPASS` 调用的轻量原生弹窗，处理首次主机指纹确认、密码、私钥口令与 MFA 验证。
* `helper`：Go 编写的私有 SFTP 桥接程序，通过标准输入输出与 Swift 主程序通信，内部拉起并管理 `/usr/bin/ssh` 进程组。
* `Resources/Licenses`：随包分发的 Go 运行时及第三方库许可证文本。

---

## 核心实现细节

### 1. 传输与浏览解耦
* **Go Helper 层**：基于 `pkg/sftp` 的多路复用连接，`upload` / `download` / `copy` / `cleanup` 放入受信号量控制的后台任务协程中运行；`list` 与 `mkdir` / `create` / `move` / `chmod` / `delete` 可并发发送，不被长传输阻塞。
* **SFTP 并发流水线**：启用 `UseConcurrentWrites(true)`、`UseConcurrentReads(true)` 与 `MaxConcurrentRequestsPerFile(32)`，上传使用 `ReadFrom`、下载使用 `WriteTo`、远程复制走流式管道，大幅提升高延迟公网 VPS 吞吐。
* **App 状态机**：区分连接中（`isConnecting`）、列目录（`isListing`）、轻量操作（`isQuickOperating`）与后台传输任务（`activeJob`）；轻量文件操作直接异步执行并刷新列表，不写入重型传输队列。

### 2. 非阻塞进程通信
* `HelperBridge` 使用独立的 `DispatchSourceRead`（分别监听 `stdout` 与 `stderr`）配合串行 `writeQueue` 和 `O_NONBLOCK` 文件描述符，在 `cancelHandler` 中安全释放句柄，避免 `NSFileHandle` 读写竞态与主线程同步等待死锁。
* `stderr` 尾部缓冲在连接失败或异常退出时可保留并通过前端“查看详情”查看原始 SSH 诊断文本。

### 3. 文件写入安全性与兼容处理
* 上传/下载/远程复制均先写入同目录随机 `.filemanager-<nonce>.part` 临时文件，完成后再提交到目标路径。
* 覆盖模式（`replace`）在远端优先通过 `posix-rename@openssh.com` 原子替换；非覆盖模式优先使用 `hardlink@openssh.com`（防并发覆盖），若目标文件系统不支持硬链接且目标确实不存在，自动降级为 `Rename`。
* 下载到本地时通过 Go `os.Root` 将路径访问限制在用户选择的目标文件夹内，防止路径穿越或符号链接逃逸；中断后留下的本地 `.part` 文件可在只读或离线状态下直接安全清理。
* 新建远程目录与空文件尊重服务器 `umask`；下载正在写入的活跃文件（如日志）时保留已读内容并给出提示。

### 4. SSH 认证与隐私边界
* 不读取或导入私钥内容，仅传递私钥路径给系统 `/usr/bin/ssh`；若留空则完全遵循本机 `~/.ssh/config` 与 `ssh-agent`。
* 会话禁用端口转发、X11 转发、Agent 转发及远程命令执行（仅请求 `sftp` 子系统），主机密钥校验保持 `StrictHostKeyChecking=ask`。

---

## 本地构建与测试

需要安装 Xcode Command Line Tools（Swift 5.9+）与 Go 1.25+。

```sh
# 构建调试或发布版 .app（产物位于 build/Moorpath.app）
scripts/build.sh debug native
scripts/build.sh release universal

# 单元测试（Swift 核心逻辑 + Go race detector）
scripts/test.sh

# 本机回环真实 OpenSSH 集成测试（覆盖密钥/密码/Agent/MFA/ProxyJump 等 12 个场景）
scripts/test-integration.sh

# 吞吐与大目录排序性能基准测试
scripts/test-performance.sh

# 打包 Universal DMG 并校验
scripts/release.sh
scripts/verify-dmg.sh dist/Moorpath-1.2.0-universal-local-unnotarized.dmg
```

> 首次构建 Go helper 时若本地 `.cache/go-mod` 为空，会自动拉取 `helper/go.mod` 中锁定的公开依赖；构建与缓存文件均已在 `.gitignore` 中排除。
