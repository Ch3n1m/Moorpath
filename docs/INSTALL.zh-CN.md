# 安装 FileManager 1.0

系统要求：macOS 14 或更新版本。Universal 应用包含 Apple Silicon 与 Intel 两种架构。

1. 打开 DMG，将 FileManager 拖到 Applications。
2. 弹出磁盘映像，从“应用程序”启动 FileManager。
3. 添加 SSH 地址或配置别名；端口、用户名留空可继承系统 SSH 配置。首次连接核对主机指纹，再输入需要的密码/口令。

## 本次构建的签名状态

文件名含 `local-unnotarized` 表示本地 ad-hoc 签名，**没有 Apple Developer ID 公证**。它不是可保证通过 Gatekeeper 的对外公证发行包。仅在确认来源及 SHA-256 后使用；若被系统阻止，可在 macOS“系统设置 → 隐私与安全性”中按系统提供的提示检查与允许打开。不要关闭系统安全机制或执行批量移除隔离属性命令。

文件名含 `notarized` 且不含 `unnotarized` 才表示发行流水线完成签名、公证与票据装订。构建状态同时记录在磁盘映像的 BUILD-INFO.txt 中。

## 恢复与卸载

站点配置及任务报告位于 `~/Library/Application Support/FileManager/`。应用不保存密码或私钥内容。重启会恢复任务记录，未完成写操作不会自动重放；连接原站点后，可在任务区核对、重试或清理有记录的临时文件。

切换站点、断开、睡眠会停止当前会话。取消不会撤销已经完成的写入或删除。删除是永久删除，没有废纸篓。

卸载时移除 Applications 中的 FileManager.app 即可；个人站点与恢复记录保留。如需删除记录，请先处理遗留临时文件，再自行移除上述 Application Support 子目录。不要删除 `~/.ssh`。
