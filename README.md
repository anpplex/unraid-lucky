# unraid-lucky

**语言 / Language**：中文 | [English](#english)

> **Unraid 插件名称**：`unraid-lucky`  
> **上游项目**：[gdy666/lucky](https://github.com/gdy666/lucky)（含标准版 **Lucky** 与全模块版 **万吉 Wanji**）  
> **作者**：APEX  
> **支持系统**：Unraid `6.9.0+` / `6.12.x` / `7.x` (`x86_64`)

`unraid-lucky` 是一款面向 Unraid 的轻量级原生插件，用于在宿主机网络环境下直接部署、更新、守护与自救管理 **Lucky / 万吉 (Wanji)** 一体化网络工具箱（DDNS、反向代理、TCP/UDP 端口转发、STUN 内网穿透、ACME 自动证书、WebDAV / FileBrowser / Rclone、Coraza WAF、Cloudflared、FRP、网络唤醒与计划任务）。

---

## 核心特性

1. **轻量插件架构，拒绝大二进制污染与 U 盘磨损**
   - `.plg` 为纯文本清单，控制层与 WebUI 打包为约 34KB 的 `.txz`，由 Unraid 插件管理器下载到 U 盘并核对 SHA-256（支持在线 `pluginURL` 检查升级，也支持离线安装）。
   - 核心与配置自动优先落盘 `/mnt/user/appdata/unraid-lucky`（按序回退 `cache` -> `disk*` -> `boot`），阵列就绪后自动完成平滑迁移；每次 Unraid 重启直接复用 `appdata` 已缓存核心，零重复下载、零引导 U 盘写入磨损。
2. **官方三源高可用拉取 + `checksums.txt` SHA-256 强校验**
   - 按 `https://release.66666.host` -> `https://lucky666.cn/release` -> `GitHub Releases` 自动探活解析最新 v3 发布版（避免仅盯 GitHub 历史归档导致版本停滞）。
   - 下载后严格核对官方 `checksums.txt` SHA-256 摘要与 64 位 ELF 头；更新前自动创建配置快照，新核心异常时自动回滚。
3. **「标准版 Lucky」与「万吉 Wanji 全功能版」一键切换**
   - 默认安装轻量均衡的 **标准版 Lucky**，可在面板随时切换为包含 Coraza WAF、gRPC 反代、FRP、Cloudflared、SMB、DLNA、FileBrowser、Rclone 的 **万吉 Wanji**（或切回标准版），并无缝共用同一 `config/` 配置目录。
   - 支持 **Stable 正式版** 与 **Beta 预览版** 通道切换，以及 `每天 / 每周 / 每月` 定时自动更新。
4. **防卡阵列优雅停机钩子（`stopping_svcs`）**
   - 阵列停止或关机前自动通过 `SIGTERM` 优雅退出 Lucky 进程，释放对 `/mnt/user/appdata` 的文件句柄占用，杜绝 Unraid 停阵列卡在 `Retry unmounting user share(s)`。
5. **免 SSH「紧急自救工具箱」与现代诊断面板**
   - 自适应 Unraid 明/暗主题，集成官方 `-r*` 实时自救操作：一键**解除登录失败锁定**、**重置账号密码为 `666/666`**、**取消安全入口**、**关闭 2FA**、**开关外网访问后台**、**实时修改后台 HTTP 端口**，不破坏既有 DDNS / 反代 / 转发业务配置。
   - 支持配置安全入口路径备注（修正「打开 Lucky 后台」跳转链接避免 404）、配置快照管理、旧版 `/boot/config/plugins/lucky/luckyconf` 一键导入及双日志实时查看。

---

## 安装方式

### 方式一：通过 Unraid 插件 URL 在线安装（推荐）

在 Unraid WebGUI 打开 **`Plugins` -> `Install Plugin`**，填入以下 URL 并点击 **Install**：

```text
https://raw.githubusercontent.com/anpplex/unraid-lucky/main/dist/unraid-lucky.plg
```

或在 Unraid 终端直接执行：

```bash
plugin install https://raw.githubusercontent.com/anpplex/unraid-lucky/main/dist/unraid-lucky.plg
```

### 方式二：离线 / 手动上传 `.plg` 安装

下载本仓库 [`dist/`](dist/) 目录中的 `unraid-lucky.plg` 与同版本的 `.txz`：

1. 先将 `.txz` 放到 Unraid 的 `/boot/config/plugins/unraid-lucky/`（目录不存在时请先创建）。
2. 再在 **`Plugins` -> `Install Plugin`** 选择 `unraid-lucky.plg` 安装。`.txz` 已存在时，插件管理器不会再次下载。

---

## 快速上手

1. 安装完成后进入 **`Settings` -> `Network Services` -> `Lucky`**。
2. 若安装时阵列已启动且网络通畅，插件会自动拉取最新 **标准版 Lucky** 核心并启动服务；若未自动就绪，点击页面主按钮 **「下载核心并启动」**（也可先在右侧切换为 **「万吉 Wanji」** 再启动）。
3. 点击 **「打开 Lucky 后台」**（默认 `http://<Unraid-IP>:16601`，初始账号 `666`，初始密码 `666`）。
4. **重要安全操作**：首次登录 Lucky 后台后，请立即**修改默认账号密码**并**设置安全入口**（例如 `/myadmin`）；随后回到 Unraid 插件页在「安全入口路径备注」填入 `/myadmin` 保存，即可继续一键直达后台。

---

## 目录与命令行说明

| 用途 | 路径 / 命令 |
| --- | --- |
| 插件设置页 | `Settings -> Network Services -> Lucky` (`/Settings/Lucky`) |
| 插件轻量配置 | `/boot/config/plugins/unraid-lucky/unraid-lucky.cfg` |
| 默认持久化根目录 | `/mnt/user/appdata/unraid-lucky/`（含 `core/`、`config/`、`backups/`、`logs/`） |
| 服务控制脚本 | `/etc/rc.d/rc.unraid-lucky {start\|stop\|restart\|status\|logs}`（无冲突时自动软链 `/etc/rc.d/rc.lucky`） |
| CLI 全功能控制器 | `/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl` |

常用终端命令示例：

```bash
# 查看详细运行状态
/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl status

# 检查并更新上游核心
/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl check-update
/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl update-core

# 手动创建配置快照
/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl backup

# 命令行紧急自救（例如解锁登录锁定 / 重置密码）
/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl rescue unlock
/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl rescue reset-user
```

---

## 本地构建与自动化测试

```bash
# 重新打包确定性 .txz 与 dist/unraid-lucky.plg
./build.sh

# 运行全套静态检查与沙箱集成测试
bash tests/test-metadata.sh
bash tests/test-luckyctl.sh
bash tests/test-action-php.sh
bash tests/test-page.sh
bash tests/test-build.sh
```

---

## 开源许可与免责声明

- 本仓库（Unraid 插件打包脚本、控制逻辑与 WebGUI 界面）采用 **[MIT License](LICENSE)** 开源。
- 本仓库**不包含也未分发**上游 Lucky / 万吉二进制程序；运行时按需下载的核心二进制归上游作者 [gdy666/lucky](https://github.com/gdy666/lucky) 所有，使用前请阅读上游[官方文档](https://lucky666.cn/docs/intro)与[使用注意事项](https://66666.host/lucky-notice/)。

---

<a id="english"></a>

## English

`unraid-lucky` is a lightweight native Unraid plugin (`6.9.0+` / `6.12.x` / `7.x`, `x86_64`) for [gdy666/lucky](https://github.com/gdy666/lucky), supporting both the **Standard Lucky** build and the full-module **Wanji (万吉)** build on the host network stack.

### Highlights

- **Lightweight, readable `.plg`**: Downloads the ~34 KB control & WebGUI package with a pinned SHA-256, and downloads upstream cores on demand into `/mnt/user/appdata/unraid-lucky` to protect your Unraid USB flash drive.
- **Multi-mirror upstream resolution & SHA-256 verification**: Resolves the latest v3 releases from official mirrors (`release.66666.host`, `lucky666.cn/release`) with GitHub fallback, verifying official `checksums.txt` SHA-256 digests and 64-bit ELF headers before atomic activation.
- **Seamless `Lucky` / `Wanji` switching**: Switch between Standard `Lucky` and full `Wanji` (`stable` or `beta` channel) in one click while sharing the same persistent `config/` directory, backed by automatic pre-update configuration snapshots and automatic rollback on startup failure.
- **Array-safe lifecycle**: Includes `event/started` and `event/stopping_svcs` hooks so Lucky stops cleanly via `SIGTERM` before Unraid unmounts user shares.
- **Built-in Emergency Self-Rescue**: Execute official `-r*` recovery flags (`-rUnlock`, `-rResetUser`, `-rCancelSafeURL`, `-rDisable2FA`, `-rSetAllowInternetaccess`, `-rSetHttpAdminPort`) directly from `Settings -> Network Services -> Lucky` without SSH.

### Installation

Paste the following URL into **`Plugins` -> `Install Plugin`** in the Unraid WebGUI:

```text
https://raw.githubusercontent.com/anpplex/unraid-lucky/main/dist/unraid-lucky.plg
```

Default Lucky Web UI port is `16601` with default credentials `666` / `666`. Change the default credentials and configure a Safe URL immediately after first login.
