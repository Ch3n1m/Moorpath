<div align="center">

# Moorpath · 泊径

**在 Mac 上，轻松管理你的服务器文件。**

一款为个人 VPS 日常维护而设计的原生 macOS 文件管理器。通过 SSH 连接服务器，像浏览本地文件夹一样查看、整理和传输远程文件。

[下载 Moorpath 1.1.0（DMG）](https://github.com/Ch3n1m/Moorpath/releases/download/v1.1.0/Moorpath-1.1.0-universal-local-unnotarized.dmg) · [所有版本](https://github.com/Ch3n1m/Moorpath/releases) · [安装说明](docs/INSTALL.zh-CN.md)

macOS 14 或更新版本 · Universal（Apple Silicon / Intel）

</div>

![Moorpath 文件浏览与传输界面，浅色外观](design/implemented/disk-capacity/light.png)

<sub>应用演示界面，使用示例数据。截图来自更名前的 FileManager，当前版本名称为 Moorpath · 泊径。</sub>

## 为日常服务器管理而做

- **浏览和整理文件**：查看远程目录、筛选当前文件列表，新建、重命名、复制、移动或删除文件，查看属性和权限。
- **上传与下载**：拖入 Finder 中的文件或文件夹，或使用工具栏上传；选择远程项目即可下载。文件夹支持递归传输。
- **常用目录随手可达**：为每台服务器固定常用目录，按 `⌘K` 快速前往固定目录、最近访问的位置或输入的路径。
- **沿用 SSH 配置**：使用已有 SSH 配置、密钥或 ssh-agent 连接；首次连接时核对服务器指纹。服务器需要启用 SFTP。
- **只读连接**：需要安心查看时开启只读，仍可浏览和下载，并阻止远程写操作。
- **掌握传输情况**：查看任务进度和逐项结果，按需导出报告或手动重试；同名文件默认保留两者。
- **了解磁盘空间**：查看当前目录所在磁盘的使用情况；服务器不支持查询时会显示不可用。
- **融入 macOS**：原生界面支持浅色、深色和跟随系统外观。

<details>
<summary>查看深色界面</summary>

![FileManager 更名前的深色界面示例](design/implemented/release/dark.png)

</details>

## 下载与安装

1. [下载 Moorpath 1.1.0 Universal DMG](https://github.com/Ch3n1m/Moorpath/releases/download/v1.1.0/Moorpath-1.1.0-universal-local-unnotarized.dmg)，打开后将 Moorpath 拖入 Applications。
2. 从“应用程序”打开 Moorpath。添加服务器时输入 IP、域名、`user@host` 或 SSH 配置别名。
3. 根据提示完成认证并核对服务器指纹，即可浏览和传输文件。

**安装提示：**当前 DMG 为本地 ad-hoc 签名，尚未经过 Apple Developer ID 签名和公证，macOS 可能阻止首次打开。请确认下载来源，并参阅[安装说明](docs/INSTALL.zh-CN.md)中的处理方式。安装包包含 Apple Silicon 和 Intel 架构，但 Intel 与 macOS 14 尚未经过实机验证。

从 FileManager 升级时，请先退出旧版；Moorpath 会沿用原有服务器配置和任务记录。详情见[安装说明](docs/INSTALL.zh-CN.md#从-filemanager-升级)。

## 使用前了解

- 删除是永久删除，目前没有废纸篓或撤销功能；取消任务不会回滚已经完成的操作。
- Moorpath 不保存密码或私钥内容。只读连接有助于避免应用内误操作，但不能替代服务器账户权限。
- 当前不支持文件预览、在线编辑、断点续传或双向同步。一次连接一台服务器；执行任务时暂时无法浏览其他目录。

## 反馈与开发

遇到问题或有功能建议，欢迎在 [GitHub Issues](https://github.com/Ch3n1m/Moorpath/issues) 中反馈；请避免分享密码、私钥或服务器敏感信息。

想从源码构建或了解实现与使用边界，请查看[技术说明](docs/TECHNICAL.zh-CN.md)、[更新记录](CHANGELOG.md)和[发布说明](docs/RELEASING.md)。第三方组件许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
