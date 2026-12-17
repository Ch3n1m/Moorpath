# 安装 Moorpath · 泊径

* **系统要求**：macOS 14 或更新版本（Universal 安装包同时包含 Apple Silicon 与 Intel 架构）。

## 安装步骤

1. 打开下载的 `.dmg` 镜像，将 **Moorpath.app** 拖入右侧 **Applications** 文件夹。
2. 弹出镜像后，从“应用程序”打开 Moorpath。
3. 点击左下角 **添加服务器**，填入服务器 IP、域名、`user@host` 或本机 `~/.ssh/config` 中的主机别名；若端口、用户名留空，会自动沿用你的 SSH 配置。
4. 首次连接同一台服务器时，按提示确认主机指纹；如有密码或私钥口令，会在弹出的原生窗口中验证。

---

## 首次打开遇到“无法验证开发者”怎么办？

名称中带有 `local-unnotarized` 的安装包使用本地 ad-hoc 签名，**未经过 Apple Developer ID 签名与公证**（带有 `notarized` 且不含 `unnotarized` 的版本才经过 Apple 公证）。

下载后可先用 `.sha256` 校验完整性；如果首次打开被 macOS 拦截：

1. 在弹窗中点击 **完成**（或好）。
2. 打开 **系统设置 → 隐私与安全性**，向下滚动找到被拦截的 Moorpath 提示，点击 **仍要打开** 即可。

---

## 本地数据存放与卸载

* **配置与记录位置**：`~/Library/Application Support/FileManager/`
  * `sites.json`：你保存的服务器地址、端口、用户名、密钥路径与固定目录（权限 `0600`）。
  * `Tasks/`：传输历史摘要、任务报告及未完成传输的本地临时索引。
  * **Moorpath 不保存密码或私钥文件内容**。
* **卸载方式**：将“应用程序”中的 `Moorpath.app` 移入废纸篓即可；如不需要保留历史配置，可自行删除 `~/Library/Application Support/FileManager/`。请勿误删 `~/.ssh`。
