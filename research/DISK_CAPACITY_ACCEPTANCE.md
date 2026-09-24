# 磁盘容量展示验收

日期：2026-09-23。本轮先创建 `DESIGN.md`，再完成容量功能；命名与其他特色功能只做研究。

## 实现

- 标题右侧显示 150 pt 宽的条状图与已用/总量。浅深主题沿用原有 Palette。
- 悬停和辅助功能说明包含当前目录所在磁盘、当前账号可用量及不足状态。≤10% 橙色，≤5% 红色；不另加常驻说明。
- Go helper 在连接及成功列目录后对解析后的路径查询 SFTP statvfs 扩展，随原响应返回容量；任务后的既有目录刷新也更新容量。
- 每次查询最多额外等待 2 秒。库的 StatVFS 无取消接口；超时后该会话不再发起容量请求，最多保留一个在途查询，随会话关闭清理。不增加 SSH 连接或远程 shell 命令。
- 容量的非法计数、溢出、权限拒绝、不支持和超时都降级为未知，不使成功的目录列表失败。切站点和断开清除旧数据，已有 operation token 防止旧会话响应写入新会话。任务结束刷新失败时清除旧容量。
- 正常浏览/传输期间显示最近快照；不是实时监控，也不包含用户配额或所有磁盘合计。

## 验证结果

| 验证 | 结果 |
| --- | --- |
| `scripts/test.sh` | 14 个 Swift 测试通过，Go 测试与 race detector 通过 |
| 新增 Go 容量测试 | 保留块、满盘、非法值/零值/溢出、扩展不支持、权限失败、路径变化、超时后不堆积请求、真实 SFTP 管道读取通过 |
| 新增 Swift 测试 | 数值合法性、预警阈值、比例、容量格式、旧 helper 响应兼容通过 |
| `scripts/test-integration.sh` | 放行本地回环监听后通过；真实 `/usr/bin/ssh` 与测试 SFTP 服务的连接/列目录响应包含容量；原有认证、文件操作、取消场景通过 |
| `scripts/build.sh` | 原生架构 debug `.app` 构建和 ad-hoc 签名校验通过 |
| 双主题与紧凑布局 | 应用自绘截图已检查，容量、断开按钮、长名称截断、底部状态栏可见 |
| 未知 / 满盘 | 演示截图确认中性 `— / —` 和红色满条 `25 GB / 25 GB` |
| `git diff --check` | 通过 |

集成测试最初在沙盒中因回环端口监听被禁止而失败，获得执行权限后通过。现有非 UTF-8 文件名集成用例因本机文件系统不接受测试名称而跳过（原有行为）；路径验证仍检查。没有访问用户真实服务器，也未验证真实多挂载盘、配额环境或 VoiceOver 实机朗读。

## 界面证据与复现

截图为实际 SwiftUI 应用的**演示数据**，不是连接服务器的取证：

- [浅色](../design/implemented/disk-capacity/light.png)
- [深色](../design/implemented/disk-capacity/dark.png)
- [不支持容量与长服务器名称](../design/implemented/disk-capacity/unavailable.png)
- [磁盘满](../design/implemented/disk-capacity/full.png)

```sh
open -n build/FileManager.app --args --demo --light --compact
open -n build/FileManager.app --args --demo --dark --compact --demo-disk-full
open -n build/FileManager.app --args --demo --light --compact --demo-disk-unavailable --demo-long-name
```

`--compact` 由已有 `--snapshot=绝对路径` 自绘验视入口处理；生成截图时设定 980 × 660 的内容尺寸请求，系统按隐藏标题栏和最小内容约束调整最终窗口，当前 Retina 位图为 1960 × 1384。截图等待布局稳定后才渲染。上面的普通启动用于状态预览，紧凑窗口可手动缩小；自动截图需再加 `--snapshot`。

交付应用：`build/FileManager.app`。未更新旧版 Universal DMG、版本号或公证状态，未执行发布或更名。
