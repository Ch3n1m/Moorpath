# FileManager 1.0.0 / 第三阶段验收

日期：2026-09-20。交付类型：本地 Universal DMG，ad-hoc 签名，未公证。

## 已完成的工程

- 任务日志与完整逐项报告移至 Application Support；任务状态在执行前落盘。重新启动将执行中任务标为“需核对”、排队任务标为“已取消”，绝不自动重放写操作。
- 本机/远程临时文件具有独立 0600 恢复记录，记录在创建前及写入前更新。重连同一站点配置后，用户可明确触发清理；清理验证记录版本、随机 ID、父目录、创建状态和普通文件类型。本地清理受 `os.Root` 限制。完整目标、未知文件和符号链接不删除。
- 任务历史上限 500、活动队列上限 100、完整列表帧预算 4 MiB。逐项协议交付改为有背压的有序主线程交付，避免事件无限入队。当前目录排序/筛选结果缓存，传输进度刷新不反复排序 10,000 项。
- 睡眠通知停止连接，唤醒提示显式重连；不重放写任务。任务恢复异常保留原文件并停止新写入。连接配置变更时禁止重试或清理旧任务。
- 新目录保留普通权限位，合并目录不改已有权限。本地以及支持 fsync 扩展的远程临时文件在关闭提交前同步；不把服务器不支持的持久性保证当作已验证。
- 1.0 图标、文件操作快捷键、图标辅助功能标签、浅深色及紧凑窗口；截图是应用自身实际 SwiftUI 视图的演示数据。
- Universal 构建（App、Askpass、Go helper 均包含 arm64/x86_64），DMG / SHA-256、只读挂载与复制安装验证、可选 Developer ID + notarytool + stapler 流水线和 macOS CI。

## 已执行的验证

| 检查 | 结果 |
| --- | --- |
| `scripts/test.sh` | Swift 11 项通过；Go 基础/恢复测试通过，race detector 通过 |
| `scripts/test-integration.sh` | 12 个真实系统 OpenSSH 场景通过，包含所有基础/恢复测试 |
| MFA | keyboard-interactive 两个提示的响应链路和 MFA 拒绝通过 |
| ProxyJump | 独立回环跳板仅开放到指定测试目的地的 direct-tcpip，真实系统 ssh 经跳板完成 CRUD/传输 |
| 系统 SFTP | 真实 `/usr/libexec/sftp-server` 子进程完成 CRUD 和传输；不使用 shell 文件操作 |
| 断线恢复 | 传输中关闭连接，旧目标保留，恢复记录存在；建立新 SFTP 客户端后仅清理记录内临时文件 |
| 清理保护 | 任意目标替换、记录不匹配、符号链接、本地目录逃逸均被拒绝 |
| 大文件 | 128 MiB 上传再下载，SHA-256 一致；约 0.312 秒，共 256 MiB，本机管道约 821 MiB/s |
| 内存观测 | 同进程测试在 GC 后的存活 Go heap 约 291 KB → 535 KB；这不是峰值 RSS、不是完整 GUI 内存数据 |
| 大目录 | 12,000 项返回前 10,000 项并标记截断，约 0.583 秒 |
| Universal | 三个可执行文件通过 `lipo -verify_arch arm64 x86_64`；Swift 编译目标 macOS 14 |
| 签名 | `codesign --verify --deep --strict` 通过，本地 ad-hoc 签名 |
| 安装 | `scripts/verify-dmg.sh` 通过映像/哈希校验、只读挂载、Applications 链接、临时位置复制安装、复制后启动和卸载清理 |
| UI | 浅深色自身视图渲染及紧凑窗口检查；原生可访问性树读取到文件行、筛选框、任务进度、菜单和辅助标签 |

12 个 SSH 场景：私钥、密码、agent、多提示 MFA、MFA 拒绝、ProxyJump、系统 SFTP、加密私钥、首次信任接受、首次信任拒绝、主机密钥变化、SFTP 未启用。所有认证材料和站点目录为临时 fixture；不使用或修改用户真实 SSH 配置/私钥。

非 UTF-8 文件名测试受当前 macOS 文件系统限制，实际创建 `0xff` 名称的部分显式跳过；校验函数拒绝逻辑通过。其余测试未将跳过算作成功。

上述性能数字是本机 `net.Pipe` SFTP 客户端与服务端同进程测量，不代表公网、加密网络性能，也不是最大资源预算。目录 API 仍先收集全部条目，极端百万项目录不在 1.0 已验证范围。

## 明确保留的外部条件

- 当前机器 `security find-identity -v -p codesigning` 返回 0 个有效身份。Developer ID 签名、Apple 公证与 Gatekeeper 干净机器放行未完成；不冒充已公证发行版。脚本支持配置既有证书及 Keychain 公证凭据后执行。
- 本机没有可运行的 Rosetta x86 环境（`arch -x86_64 /usr/bin/true` 返回 Bad CPU type）。Intel 已交叉构建和结构验证，未做 Intel 实机运行；macOS 14 实机也未提供。
- 未提供用户真实服务器凭据；兼容验证基于受控服务和本机系统 SFTP。企业自定义 MFA、多级跳板、用户 Finder 环境的 agent 特例仍需按现场确认。
- 原生 Askpass 完整人工输入、Finder 拖入全流程及真实系统睡眠周期没有计为自动通过。UI 工具曾长时间阻塞，因此没有假定菜单/控件可访问性读取等同全部人机流程验收。
- 强制退出后的恢复记录不承诺断电事务；创建与标记之间极小窗口遇到无法确认归属的临时文件会保留给人工核对，不冒险删除。
- GitHub Actions 配置已加入，未收到远程执行结果前不称其通过。向 origin 推送曾被自动审批拒绝，须获得对 `https://github.com/Ch3n1m/FileManager.git` 的具体授权后再执行。

## 发布范围

完整本地交付见 `dist/FileManager-1.0.0-universal-local-unnotarized.dmg` 及同名 SHA-256。使用、安装、公证和发布步骤见 README、`docs/INSTALL.zh-CN.md`、`docs/RELEASING.md`；版本变化见 CHANGELOG。

项目原有 Git 基线为 `855722e`。本阶段已按发布计划、恢复机制、打包工程分节点提交，最终代码/文档将用附注标签 `v1.0.0` 固定。远程同步状态以最终 Git 检查为准；本地提交与被阻止的推送严格区分。
