<div align="center">

# Moorpath · 泊径

**轻量、顺手的原生 macOS 服务器文件管理器**

基于 SwiftUI + 系统 OpenSSH + Go SFTP Helper 构建，直接复用本机 `~/.ssh/config` 与 `ssh-agent`，像使用本地访达一样管理你的 Linux / VPS 远程文件。

[下载最新版本（Releases）](https://github.com/Ch3n1m/Moorpath/releases/latest) · [所有版本](https://github.com/Ch3n1m/Moorpath/releases) · [安装说明](docs/INSTALL.zh-CN.md)

macOS 14+ · Universal（Apple Silicon / Intel）· MIT License

</div>

![Moorpath 浅色界面](docs/images/moorpath-light.png)

<details>
<summary>查看深色外观</summary>

![Moorpath 深色界面](docs/images/moorpath-dark.png)

</details>

---

## 为什么做 Moorpath

很多远程文件管理软件要么是庞大的 Electron 套壳，要么塞满终端、监控图表、云盘同步，还要求重新导入私钥和密码。

Moorpath 只做一件事：**让你在 Mac 上舒服地看目录、改文件、传文件**——体积小、原生控件、不碰私钥内容，日常维护 VPS 够快够稳。

## 主要特性

* **无缝复用系统 SSH 配置**
  * 直接调用 macOS 自带 `/usr/bin/ssh`，支持 `~/.ssh/config` 别名、`ssh-agent`、加密私钥、`ProxyJump` 跳板机与多步 MFA 交互验证。
  * 不保存账号密码，也不读取私钥文件内容；仅在需要时通过原生认证弹窗将口令交给系统 SSH。
* **传输与浏览互不阻塞**
  * 底层采用并发读写流水线，支持文件与目录递归上传/下载、直接从访达拖入上传。
  * 后台传输大文件时，前台依然可以自由切换目录、查看属性或执行轻量操作。
* **轻量操作即时响应**
  * 新建文件夹/空文件、重命名、移动、删除、修改八进制权限（支持 `644` / `0644`）即时完成，不打扰底部传输列表。
  * 列表直接展示符号链接目标路径（`→ target`），支持双击进入目录软链；跳转路径支持 `~` 与 `~/...`。
* **日常运维顺手细节**
  * **常用目录书签**：为每台服务器固定最多 20 个常用目录，`⌘K` 一键直达固定目录、最近访问与常见路径。
  * **磁盘空间概览**：标题栏右侧展示当前目录所在文件系统的已用 / 总量，可用空间不足时变色提示。
  * **连接排障可见**：连接失败时给出中文原因分类，并可点“查看详情”复制 SSH 原始诊断输出。
* **防误操作设计**
  * 支持将生产服务器设为**只读连接**（可浏览、下载与查看属性，阻止远程写入）。
  * 删除前二次确认；同名处理默认“保留两者”；传输中断保留本地恢复记录，可清理未完成的 `.part` 临时文件（本地下载临时文件在只读或离线状态下也能清理）。

---

## 常用快捷键

| 快捷键 | 功能 | 快捷键 | 功能 |
| --- | --- | --- | --- |
| `⌘N` | 添加服务器 | `⌘⇧U` | 上传文件或文件夹 |
| `⌘K` | 前往目录 | `⌘⇧D` | 下载选中项目 |
| `⌘R` | 刷新当前目录 | `⌘⇧N` | 新建文件夹 |
| `⌘↑` / `⌘↓` | 上级目录 / 进入目录 | `⌘I` | 属性与权限 |
| `⌘⌥C` | 复制选中绝对路径 | `⌘⇧.` | 显示/隐藏点文件 |
| `⌘⌫` | 永久删除选中项目 | — | — |

---

## 安装与首次打开

1. 从 [Releases](https://github.com/Ch3n1m/Moorpath/releases/latest) 下载 Universal DMG（`Moorpath-1.2.0-universal-local-unnotarized.dmg`）。
2. 打开 DMG，将 **Moorpath.app** 拖入 **Applications**。
3. 从“应用程序”打开。点击“添加服务器”，填写 IP、域名、`user@host` 或 `~/.ssh/config` 里的主机别名即可连接。

> **关于未公证提醒**：当前个人本地构建采用 ad-hoc 签名（未经过 Apple Developer ID 公证）。首次打开若被 macOS 拦截，请在**系统设置 → 隐私与安全性**中点击“仍要打开”。更多细节见 [安装说明](docs/INSTALL.zh-CN.md)。

---

## 从源码构建

环境要求：macOS 14+、Xcode Command Line Tools（Swift 5.9+）、Go 1.25+。

```sh
# 1. 构建原生 .app（产物位于 build/Moorpath.app）
scripts/build.sh

# 2. 运行 Swift + Go 单元测试
scripts/test.sh

# 3. 打包 Universal DMG（需干净的 Git 工作区）
scripts/release.sh
```

> 请使用 `scripts/build.sh` 构建并运行 `.app`（完整连接依赖打包在 `.app/Contents/Helpers/` 中的辅助二进制），不要直接用 `swift run`。

---

## 当前取舍

为了让软件保持轻巧与可预测，以下功能目前不在范围内：

* 不内置完整 SSH 终端、在线代码编辑器、文件预览（Quick Look）、断点续传或双向同步。
* 远程删除为直接删除（无废纸篓）；单窗口一次连接一台服务器。
* 服务端需要已启用可用的 SFTP 子系统。

---

## 更多文档与许可

* [安装说明](docs/INSTALL.zh-CN.md) · [技术与架构说明](docs/TECHNICAL.zh-CN.md) · [更新日志](CHANGELOG.md) · [发布流程](docs/RELEASING.md)
* 开源许可：[MIT License](LICENSE) · 第三方组件声明：[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
