# `unraid-lucky` Unraid 插件设计规格说明

- **日期**：2026-12-25
- **项目仓库**：`https://github.com/anpplex/unraid-lucky`
- **本地工作目录**：`/Users/anpple/agy/unraid-lucky`
- **插件标识（Plugin Name）**：`unraid-lucky`
- **作者署名**：`APEX`
- **开源许可证**：`MIT`（仅涵盖本仓库的 Unraid 插件适配代码、控制脚本、WebUI 与打包逻辑；按需下载的上游 `Lucky` / `万吉 (Wanji)` 二进制核心归上游作者 `gdy666` 所有，遵循上游使用条款与隐私说明）
- **兼容系统**：Unraid `6.9.0+`（含 `6.12.x` 与 `7.x`，架构 `x86_64`）

---

## 1. 背景与设计目标

`gdy666/lucky`（含全模块构建版「万吉 Wanji」）是面向家庭服务器与 NAS 的一体化网络工具箱，提供 DDNS、反向代理、TCP/UDP 端口转发、STUN 穿透、ACME 自动证书、WebDAV/FTP/SMB/FileBrowser/Rclone、Coraza WAF、Cloudflared/FRP 与计划任务等能力。

在 Unraid 上直接以原生插件方式运行 Lucky，相比 Docker 容器具备以下天然优势：
- 直接工作在宿主机网络命名空间（原生支持动态 IPv6 绑定、STUN 穿透、Wake-on-LAN 广播与低端口监听），且不受 Docker 服务重启或阵列重建期间网络中断影响；
- 可在 Unraid `Settings -> Network Services -> Lucky` 中直接完成生命周期控制、版本升级与被锁后台时的紧急自救。

本插件的核心设计目标：
1. **仓库与安装包轻量化**：`.plg` 内嵌几十 KB 的控制层 `.txz`（同时支持在线 `pluginURL` 更新与离线上传单文件 `.plg` 安装），Git 仓库不提交几十 MB 的上游二进制，也不产生每日无意义重打包提交。
2. **三源高可用拉取与强校验**：优先对接 Lucky v3 官方实时发布站 `https://release.66666.host` 与官方备用源 `https://lucky666.cn/release`（可获取最新 `v3.8.1+` 正式版及 `beta` 通道），兜底 `https://github.com/gdy666/lucky/releases`，并使用官方 `checksums.txt` 完成 SHA-256 完整性校验。
3. **双变体无缝切换**：默认安装 **标准版 `Lucky`**，支持在面板一键切换为 **全功能版 `万吉 (Wanji)`**（或切回标准版），共用同一 `config/` 配置目录。
4. **U 盘磨损保护与防卡阵列**：自动优先落盘 `/mnt/user/appdata/unraid-lucky`（按序回退 `cache`、`disk*`、`boot`），并在 `stopping_svcs` 事件优雅停机释放挂载句柄，杜绝停阵列时卡在 `Retry unmounting user share(s)`。
5. **现代交互面板与免 SSH 紧急自救**：采用深浅色自适应现代控制面板，内置官方 `-r*` 实时紧急自救工具箱、配置快照备份与实时日志诊断。

---

## 2. 仓库目录结构

```text
unraid-lucky/
├── .github/
│   └── workflows/
│       └── ci.yml                       # Shell/PHP/XML 静态检查、确定性构建验证与沙箱单测
├── assets/
│   └── unraid-lucky.png                 # 插件高清图标（供 CA / .plg Icon 与页面品牌头使用）
├── dist/
│   ├── unraid-lucky.plg                 # 自包含插件清单（内嵌轻量 .txz 的 Base64 与 SHA-256 校验）
│   └── unraid-lucky-<ver>-x86_64-1.txz  # Slackware 安装包产物
├── docs/
│   └── superpowers/
│       └── specs/
│           └── 2026-12-25-unraid-lucky-design.md
├── src/
│   ├── etc/
│   │   └── rc.d/
│   │       └── rc.unraid-lucky          # Slackware 风格服务脚本（并在无冲突时维护 rc.lucky 软链）
│   └── usr/
│       └── local/
│           └── emhttp/
│               └── plugins/
│                   └── unraid-lucky/
│                       ├── Lucky.page                   # Unraid WebGUI 页面（Menu="NetworkServices" 首行）
│                       ├── README.md                    # Unraid 内置插件摘要说明
│                       ├── unraid-lucky.png             # 本地离线图标（随包分发，无外网依赖）
│                       ├── default/
│                       │   └── unraid-lucky.cfg         # 默认插件配置
│                       ├── event/
│                       │   ├── started                  # 阵列启动事件：触发迁移与自动启动、应用定时任务
│                       │   └── stopping_svcs            # 阵列停止服务事件：优雅停止进程，释放 appdata 占用
│                       ├── include/
│                       │   └── Action.php               # JSON 控制接口（CSRF 校验、白名单参数校验）
│                       └── scripts/
│                           └── luckyctl                 # 核心 CLI 控制器（存储选路、三源拉取、校验、启停、自救、备份）
├── tests/
│   └── test-luckyctl.sh                 # 本地沙箱集成测试（模拟 Unraid 目录与上游源响应）
├── build.sh                             # 确定性构建脚本（生成 .txz 与 dist/unraid-lucky.plg）
├── LICENSE                              # MIT License + 上游二进制权属声明
└── README.md                            # 中英双语使用说明、安装指南与排障文档
```

---

## 3. 配置模型与持久化目录策略

### 3.1 插件配置文件（`/boot/config/plugins/unraid-lucky/unraid-lucky.cfg`）

采用标准 `KEY="VALUE"` INI/Shell 兼容格式，仅保存插件自身轻量元数据（不频繁写入，保护引导 U 盘）：

| 键名 | 默认值 | 允许取值 / 校验规则 | 说明 |
| --- | --- | --- | --- |
| `ENABLED` | `"yes"` | `yes` \| `no` | 是否启用开机/阵列启动后自动运行 |
| `DATA_DIR` | `"auto"` | `auto` 或以 `/` 开头且不含 `..` 的安全绝对路径 | 持久化根目录策略 |
| `VARIANT` | `"lucky"` | `lucky` \| `wanji` | 核心变体：`lucky`（标准版）或 `wanji`（万吉全功能版） |
| `CHANNEL` | `"stable"` | `stable` \| `beta` | 版本通道：`stable` 仅匹配正式版，`beta` 包含 `beta/rc` 预览版 |
| `WEB_PORT` | `"16601"` | `1`–`65535` 整数 | Web 后台 HTTP 端口（用于面板连通性探测、「打开后台」跳转及初始化端口同步） |
| `SAFE_URL` | `""` | 空串或 `/[A-Za-z0-9._/-]*` | 安全入口路径备注（仅用于面板拼装「打开 Lucky 后台」快捷链接，避免用户设置安全入口后从插件点击跳转 404） |
| `UPDATE_SCHEDULE` | `"off"` | `off` \| `daily` \| `weekly` \| `monthly` | 上游核心定时检查更新周期（写入 `/etc/cron.d/unraid-lucky`） |
| `AUTO_RESTART_AFTER_UPDATE` | `"yes"` | `yes` \| `no` | 更新或切换核心变体后若原服务运行中，是否自动重启生效 |
| `EXTRA_ARGS` | `""` | 仅允许 `[A-Za-z0-9._/:=-]` 与空格，拒绝任何 Shell 元字符（`; & | $ \` < >` 等） | 传给 Lucky 进程的附加安全启动参数 |

### 3.2 持久化数据目录选路与平滑迁移

`luckyctl` 每次执行时通过 `choose_data_dir()` 解析实际可写目录 `DATA_DIR_ACTUAL`：

1. 若 `DATA_DIR != "auto"`：校验路径安全性（禁止 `/`、`/boot` 根目录、`/etc`、`/usr`、`/var`、`/proc`、`/sys`、`/dev` 等系统目录）并测试可写；若不可用（例如阵列未挂载），记录 `DATA_REASON="configured-unavailable"` 并继续按自动规则降级。
2. 自动选路顺序：
   - `/mnt/user/appdata/unraid-lucky`（`array-appdata`，首选）
   - `/mnt/cache/appdata/unraid-lucky`（`cache-appdata`）
   - `/mnt/disk*/appdata/unraid-lucky`（`disk-appdata`，仅当父级 `appdata` 已存在且可写）
   - `/boot/config/plugins/unraid-lucky/data`（`boot-fallback`，阵列未启动时的兜底）
3. **自动迁移规则**：
   - 当 `DATA_DIR_ACTUAL` 解析到 `appdata` 目录且该目录下尚无核心或配置，而 `/boot/config/plugins/unraid-lucky/data` 中已有插件早期下载的核心或初始化配置时，自动将 `core/` 与 `config/` 复制迁移至 `appdata` 目录，确保「安装时阵列未启动 -> 随后启动阵列」场景无缝衔接。
   - 若检测到旧版插件遗留配置目录 `/boot/config/plugins/lucky/luckyconf` 存在且当前 `config/` 为空，支持通过 `luckyctl import-legacy`（及面板提示按钮）一键导入旧配置，不静默破坏旧目录。

### 3.3 数据目录内部布局

```text
<DATA_DIR_ACTUAL>/
├── core/
│   ├── lucky                  # 当前激活的上游二进制（0755）
│   ├── lucky.prev             # 上一次成功运行的核心备份（用于升级失败自动回滚）
│   └── metadata.env           # 记录 INSTALLED_VERSION、INSTALLED_VARIANT、INSTALLED_CHANNEL、INSTALLED_SHA256、UPDATED_AT
├── config/                    # 传递给 `lucky -cd <DATA_DIR_ACTUAL>/config` 的持久化配置目录（lucky 与 wanji 通用）
├── backups/
│   └── lucky-config-YYYYmmdd-HHMMSS.tar.gz   # 升级核心前或手动触发的配置快照（最多保留最近 10 份）
└── logs/
    ├── lucky.log              # Lucky 主进程标准输出与错误日志（超过 10MB 时启动/重开自动轮转 .1）
    └── luckyctl.log           # 插件控制、下载校验与自救操作审计日志
```

运行时二进制同步至 `/usr/local/sbin/lucky-unraid`（并在 `/usr/local/sbin/lucky` 未被其他包占用或指向本插件时建立软链），避免直接在慢速介质或 FUSE 层反复加载执行映像。

---

## 4. 上游版本解析、下载校验与原子更新（`luckyctl`）

### 4.1 三源高可用探测

上游源按优先级排序：
1. **官方主源**：`https://release.66666.host`
2. **官方备用源**：`https://lucky666.cn/release`
3. **GitHub 兜底源**：`https://api.github.com/repos/gdy666/lucky/releases/latest` + `https://github.com/gdy666/lucky/releases/download`

版本与构建包解析流程：
1. **官方源目录解析（源 1 / 源 2）**：
   - 请求 `<BASE_URL>/` HTML 目录列表，提取形如 `v<数字>[A-Za-z0-9._+-]*` 的版本目录。
   - 按通道过滤：`CHANNEL="stable"` 仅保留纯数字点分版本 `^v[0-9]+(\.[0-9]+)*$`（例如 `v3.8.1`）；`CHANNEL="beta"` 同时允许含 `beta` / `rc` 后缀版本（例如 `v3.10.0beta`），并按自然版本号排序（正式版优先于同基线预览版）取最新 `<RELEASE_TAG>`。
   - 请求 `<BASE_URL>/<RELEASE_TAG>/` 获取子产品目录，匹配 `^[0-9][A-Za-z0-9._+-]*_${VARIANT}$`（如 `3.8.1_lucky` 或 `3.8.1_wanji`），提取 `<CORE_VERSION>`。
   - 构造文件名：
     - `VARIANT="lucky"`：`lucky_${CORE_VERSION}_Linux_x86_64.tar.gz`
     - `VARIANT="wanji"`：`lucky_${CORE_VERSION}_Linux_x86_64_wanji.tar.gz`
   - 拉取同目录下的 `checksums.txt`，执行 `tr -d '\r'` 消除 CRLF 后精确匹配目标文件名对应的 64 位十六进制 SHA-256 摘要。
2. **GitHub 兜底解析（源 3，当源 1 与源 2 均不可达时触发）**：
   - 查询 GitHub `releases/latest` JSON（或通过 `/releases/latest` 302 跳转解析 `<TAG>`），构造同格式文件名下载；若 GitHub Release 未附带 `checksums.txt`，则在日志标记 `sha256=unverified-github-fallback` 并强制校验压缩包解压结构与 64 位 Linux ELF 魔数（`\x7fELF\x02\x01`）。

### 4.2 原子安装与失败回滚

1. 在临时目录下载 `.tar.gz.part` 成功后原子重命名为 `.tar.gz`。
2. 校验 SHA-256 摘要（官方源必须 100% 匹配，不一致立即中止并清理临时文件）。
3. 解压提取 `lucky` 可执行文件，验证文件非空且前 6 字节为合法 64 位小端 ELF 头（`\x7fELF\x02\x01`；仅在本地跨平台沙箱单测显式注入 `LUCKY_TEST_ALLOW_SCRIPT_BIN=1` 时允许 `#!/` 测试桩脚本执行，同时单测单独覆盖默认模式下的 ELF 魔数校验与非法文件拒绝），赋予 `0755` 权限。
4. 若 `config/` 非空，先调用 `backup_config` 生成配置快照并清理超出 10 份的旧备份。
5. 若当前已有 `core/lucky`，备份为 `core/lucky.prev`；原子替换 `core/lucky` 并同步 `/usr/local/sbin/lucky-unraid`、写入 `core/metadata.env`。
6. 若服务此前处于运行态且 `AUTO_RESTART_AFTER_UPDATE="yes"`，执行重启；若新核心启动后进程存活探测失败，自动将 `core/lucky.prev` 回滚恢复并重新拉起旧核心，向前端返回明确错误摘要。

---

## 5. 服务生命周期与紧急自救命令

### 5.1 进程启停与端口探测

- **启动命令**：在工作目录 `<DATA_DIR_ACTUAL>/config` 下通过 `nohup /usr/local/sbin/lucky-unraid -cd "<DATA_DIR_ACTUAL>/config" <安全拆分后的 EXTRA_ARGS> >> "<LOG_FILE>" 2>&1 &` 后台启动，写入 PID 文件 `/var/run/unraid-lucky/lucky.pid`。
- **PID 严格核验**：`is_running()` 不仅检查 `kill -0 <pid>`，还读取 `/proc/<pid>/cmdline`（或 `/proc/<pid>/exe`）确认进程确实属于 `lucky-unraid` / `lucky`，防止 Unraid 重启或 PID 复用误判。
- **后台连通性探测**：通过 `ss -ltn` / `netstat -ltn` 或本地 `http://127.0.0.1:${WEB_PORT}/` TCP/HTTP 探针（任何 HTTP 状态码如 `200`/`302`/`404` 均视为端口已监听响应，因开启安全入口后根路径默认返回不显露后台的状态）判断 `backend=yes|no`。
- **优雅停止（`stop` & `event/stopping_svcs`）**：发送 `SIGTERM` 并最多等待 15 秒轮询退出；超时仍存活再发 `SIGKILL`，清理 PID 文件，确保停止阵列时零残留句柄。

### 5.2 紧急自救子命令（`luckyctl rescue <op> [arg]`）

封装 Lucky v3 官方实时自救参数，统一以 `(cd "<CONFIG_DIR>" && /usr/local/sbin/lucky-unraid -cd "<CONFIG_DIR>" <flag> [arg])` 执行并记录审计日志：

| 自救动作标识 (`<op>`) | 对应上游参数 | 参数校验 | 用途 |
| --- | --- | --- | --- |
| `unlock` | `-rUnlock` | 无附加参数 | 立即解除登录失败次数锁定 |
| `reset-user` | `-rResetUser` | 无附加参数 | 重置后台账号与密码为 `666 / 666` |
| `cancel-safe-url` | `-rCancelSafeURL` | 无附加参数（执行成功后同步清空 `unraid-lucky.cfg` 中的 `SAFE_URL` 备注） | 取消安全入口限制 |
| `disable-2fa` | `-rDisable2FA` | 无附加参数 | 禁用异常的 2FA 两步验证 |
| `allow-internet` | `-rSetAllowInternetaccess true` | 固定布尔值 | 临时允许非私网/外网 IP 访问后台 |
| `deny-internet` | `-rSetAllowInternetaccess false` | 固定布尔值 | 关闭外网访问后台（恢复安全默认） |
| `set-http-port` | `-rSetHttpAdminPort <port>` | `1`–`65535` 整数（成功后同步更新 `WEB_PORT`） | 端口冲突时实时修改 HTTP 管理端口 |

---

## 6. Unraid WebGUI 面板与接口设计

### 6.1 页面入口（`Lucky.page`）

文件头严格保持 `Menu="NetworkServices"` 位于第一行（确保 Unraid 6.12 / 7.x 收藏夹与导航索引正常）：

```ini
Menu="NetworkServices"
Title="Lucky"
Icon="unraid-lucky.png"
Type="php"
---
```

视觉与布局规范（深浅色自适应，与 Unraid 原生主题无缝融合）：
1. **顶部品牌与状态总览卡**：
   - 品牌图标、标题 `Lucky`、副标题（`Lucky / 万吉 一体化网络工具箱 · 作者 APEX`）；
   - 实时状态胶囊：`服务运行中 / 未运行`、`管理端口已就绪 / 未响应`、`当前核心（如 标准版 Lucky v3.8.1 / 万吉 Wanji v3.8.1 / 未安装）`；
   - 快捷微按钮：`检查/更新核心`、`立即备份配置`；
   - 双列关键摘要：持久化目录、目录策略、核心变体与版本、管理后台地址、进程 PID、配置目录路径、日志路径、定时更新策略。
2. **主工作流双栏区**：
   - **左栏「下一步主操作与服务控制」**：根据 `next_action`（`repair` / `start` / `restart` / `open`）高亮唯一推荐主按钮（例如未装核心时显示「下载核心并启动」，运行正常时显示「打开 Lucky 后台」并自动拼接 `http://<Unraid-IP>:<WEB_PORT><SAFE_URL>`），下方配简洁的 `启动 / 停止 / 重启` 按钮与首次登录提示（默认账号密码 `666 / 666`，登录后请及时修改并设置安全入口）。
   - **右栏「运行与核心设置」**：
     - 核心变体切换（`标准版 Lucky（推荐，16MB 均衡核心）` / `万吉 Wanji 全功能版（含 WAF / FRP / Cloudflared / Rclone / FileBrowser）`）+ 更新通道（`正式版 Stable` / `预览版 Beta`）；
     - 开机/阵列自启开关（`ENABLED`）、核心自动更新周期（`关闭 / 每天 / 每周 / 每月`）；
     - Web 后台端口（`WEB_PORT`）与安全入口备注（`SAFE_URL`，用于修正跳转链接）；
     - 持久化目录模式（`自动选择 appdata（推荐）` / `自定义路径`）；
     - 折叠高级项：更新后自动重启开关、额外启动参数 `EXTRA_ARGS`。
3. **底部双栏「紧急自救工具箱 & 日志与备份诊断区」**：
   - **左栏「紧急自救工具箱」**：被锁门外时免 SSH 一键自救按钮组（`解除登录锁定`、`重置密码为 666`、`取消安全入口`、`关闭 2FA`、`允许/禁止外网访问后台`、`修改后台 HTTP 端口`），破坏性操作（重置密码、取消安全入口、关闭 2FA、放开外网访问）在前端触发 `confirm()` 二次确认。同时显示最近配置备份列表与路径说明。
   - **右栏「实时日志工作台」**：支持切换查看 `Lucky 运行日志 (lucky.log)` 与 `插件控制/更新日志 (luckyctl.log)`，带一键刷新与清空日志按钮。

### 6.2 后端接口安全（`include/Action.php`）

- **CSRF 防护**：Unraid `emhttp` 对 POST 请求自动校验 `csrf_token`，前端每次 `fetch` 均携带从 `/var/local/emhttp/var.ini` 读取的 `csrf_token`；`Action.php` 同时在 PHP 层二次核对 `hash_equals($expectedCsrf, $_POST['csrf_token'])`（在非 Unraid CLI 单测环境下可通过显式测试环境变量受控测试）。
- **零命令拼接注入**：所有传递给 `luckyctl` 的动作名与参数均经过严格枚举白名单与正则校验，并使用 `escapeshellarg()` 逐项转义，绝不直接拼接用户输入执行 Shell。

---

## 7. 构建、验证与开源发布方案

1. **确定性构建（`build.sh`）**：
   - 生成标准 Slackware `install/slack-desc` 与 `install/doinst.sh`；
   - 使用统一文件权限与确定性 `tar` 参数打包 `dist/unraid-lucky-<version>-x86_64-1.txz`，计算 SHA-256 并以 Base64 内嵌生成 `dist/unraid-lucky.plg`；
   - `.plg` 的 `pluginURL` 指向 `https://raw.githubusercontent.com/anpplex/unraid-lucky/main/dist/unraid-lucky.plg`，支持 Unraid 插件中心原生检查更新；卸载段（`Method="remove"`）仅停止服务并清理 `/usr/local/emhttp/plugins/unraid-lucky`、`/etc/cron.d/unraid-lucky`、运行态软链与 `/boot/config/plugins/unraid-lucky/*.txz`，**保留 `appdata` 用户配置数据不误删**。
2. **自动化测试与静态检查（`tests/test-luckyctl.sh` & `.github/workflows/ci.yml`）**：
   - `bash -n` 检查全部 Shell 脚本语法；
   - `php -l` 检查 `Lucky.page`（提取 PHP 段）与 `Action.php` 语法；
   - `xmllint --noout dist/unraid-lucky.plg` 校验插件清单合法性；
   - 沙箱集成测试：在临时目录模拟 Unraid `/boot`、`/mnt/user/appdata` 与本地 Mock HTTP 发布源（含 CRLF `checksums.txt` 与伪造 64 位 ELF 核心脚本），端到端测试目录自动选路、boot->appdata 迁移、`lucky`/`wanji` 双变体下载与 SHA-256 校验、篡改包拦截、启停生命周期、自救命令参数转发以及配置快照备份。
3. **开源仓库交付**：
   - 本地全部检查与集成测试 100% 通过后，使用 `gh repo create anpplex/unraid-lucky --public` 创建公开仓库并推送完整代码与构建产物。
