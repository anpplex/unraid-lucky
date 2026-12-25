# `unraid-lucky` Unraid Plugin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 构建、验证并开源发布面向 Unraid 6.9+ / 7.x 的 `unraid-lucky` 原生插件（支持官方三源高可用拉取与 SHA-256 强校验、标准版 Lucky / 万吉 Wanji 双变体无缝切换、`appdata` 自动持久化与停阵列优雅卸载、现代自适应面板与免 SSH 紧急自救工具箱）。

**Architecture:** 采用轻量自包含 `.plg`（内嵌仅含控制层与 UI 的确定性 `.txz`），运行时由 `luckyctl` 对接官方实时发布站 `release.66666.host`、`lucky666.cn/release` 与 `GitHub Releases` 拉取核心并做 `checksums.txt` SHA-256 + ELF64 校验；运行数据优先落盘 `/mnt/user/appdata/unraid-lucky` 并在 `stopping_svcs` 钩子优雅释放句柄；前端 `Lucky.page` 通过带 CSRF 与白名单校验的 `include/Action.php` 驱动全部状态、配置、备份与官方 `-r*` 自救指令。

**Tech Stack:** POSIX/Bash (`luckyctl`, `rc.unraid-lucky`, Unraid event hooks), PHP 8 (`Lucky.page`, `Action.php`), Vanilla HTML/CSS/JS (native `<dialog>`, adaptive light/dark theme), Python 3 (`tarfile` + `lzma` deterministic `.txz` builder & test mock server), GitHub Actions CI.

## Global Constraints

- Plugin Name: `unraid-lucky`, Author: `APEX`, License: `MIT` (仅插件适配层开源，上游 Lucky/万吉核心遵循 `gdy666` 官方条款与隐私说明)
- Minimum Unraid Version: `6.9.0`, Architecture: `x86_64`
- WebGUI Page: `/usr/local/emhttp/plugins/unraid-lucky/Lucky.page`, first line MUST be `Menu="NetworkServices"`, `.plg` `launch="Settings/Lucky"`
- Git Repository: `/Users/anpple/agy/unraid-lucky` -> `https://github.com/anpplex/unraid-lucky` (绝不提交上游几十 MB 二进制到 Git)
- Upstream Mirrors: `https://release.66666.host` -> `https://lucky666.cn/release` -> `https://api.github.com/repos/gdy666/lucky/releases/latest`
- Variants: `lucky` (default) | `wanji`; Channels: `stable` (default) | `beta`
- Security: 严禁命令拼接注入，所有 PHP -> Shell 调用走枚举白名单 + `escapeshellarg()` + `csrf_token` 校验；`.txz` 打包必须剔除 `.DS_Store` / `._*` AppleDouble 文件并保持 `uid=0,gid=0,mtime=0` 确定性构建。

---

### Task 1: 仓库基础元数据、默认配置与高清离线图标

**Files:**
- Create: `/Users/anpple/agy/unraid-lucky/.gitignore`
- Create: `/Users/anpple/agy/unraid-lucky/LICENSE`
- Create: `/Users/anpple/agy/unraid-lucky/VERSION`
- Create: `/Users/anpple/agy/unraid-lucky/assets/unraid-lucky.png`
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/unraid-lucky.png`
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/README.md`
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg`
- Test: `/Users/anpple/agy/unraid-lucky/tests/test-metadata.sh`

**Interfaces:**
- Produces: 默认配置文件 `default/unraid-lucky.cfg`（包含 `ENABLED`、`DATA_DIR`、`VARIANT`、`CHANNEL`、`WEB_PORT`、`SAFE_URL`、`UPDATE_SCHEDULE`、`AUTO_RESTART_AFTER_UPDATE`、`EXTRA_ARGS` 9 个标准键）与 256x256 PNG 插件图标。

- [ ] **Step 1: 编写元数据与默认配置校验测试 `tests/test-metadata.sh`（RED）**
- [ ] **Step 2: 运行 `bash tests/test-metadata.sh` 确认失败（RED）**
- [ ] **Step 3: 生成 `.gitignore`、`LICENSE`、`VERSION`、`default/unraid-lucky.cfg`、插件内置 `README.md` 与 `unraid-lucky.png` 图标（GREEN）**
- [ ] **Step 4: 运行 `bash tests/test-metadata.sh` 确认通过（GREEN）**
- [ ] **Step 5: Git 提交 Task 1**

---

### Task 2: `luckyctl` 核心控制器与 Unraid 沙箱端到端测试

**Files:**
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl`
- Create: `/Users/anpple/agy/unraid-lucky/src/etc/rc.d/rc.unraid-lucky`
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/event/started`
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/event/stopping_svcs`
- Test: `/Users/anpple/agy/unraid-lucky/tests/test-luckyctl.sh`

**Interfaces:**
- Consumes: `default/unraid-lucky.cfg`
- Produces: `luckyctl` CLI 子命令：
  - `status`（输出 `key=value` 行，含 `running`, `pid`, `backend`, `enabled`, `data_dir`, `data_mode`, `variant`, `channel`, `core_version`, `core_variant`, `core_size`, `core_path`, `runtime_bin`, `config_dir`, `backup_dir`, `backup_count`, `latest_backup`, `log_file`, `ctl_log_file`, `web_port`, `safe_url`, `web_url`, `update_schedule`, `legacy_dir_detected`, `next_action`）
  - `check-update`（查询上游最新可用版本与当前已装版本对比）
  - `install-core` / `update-core`（三源解析、CRLF `checksums.txt` SHA-256 校验、ELF64 魔数校验、更新前配置快照、失败自动回滚）
  - `start` / `stop` / `restart` / `autostart` / `repair`
  - `backup` / `list-backups` / `import-legacy`
  - `apply-schedule`（管理 `/etc/cron.d/unraid-lucky`）
  - `rescue <unlock|reset-user|cancel-safe-url|disable-2fa|allow-internet|deny-internet|set-http-port> [port]`
  - `logs [service|ctl] [lines]` / `clear-logs`

- [ ] **Step 1: 编写沙箱集成测试 `tests/test-luckyctl.sh`（覆盖选路优先级、`boot->appdata` 自动迁移、本地 Mock 官方源 CRLF `checksums.txt` 解析、`lucky`/`wanji` 双变体与 `stable`/`beta` 通道过滤、SHA-256 篡改拒绝、ELF64 魔数校验、进程启停与 `stopping_svcs`、7 项 `-r*` 紧急自救指令转发、配置备份与旧版导入）（RED）**
- [ ] **Step 2: 运行 `bash tests/test-luckyctl.sh` 确认失败（RED）**
- [ ] **Step 3: 实现 `luckyctl`、`rc.unraid-lucky`、`event/started` 与 `event/stopping_svcs`（GREEN）**
- [ ] **Step 4: 运行 `bash -n` 与 `bash tests/test-luckyctl.sh` 确认全部断言通过（GREEN）**
- [ ] **Step 5: Git 提交 Task 2**

---

### Task 3: `Action.php` 安全 JSON 后端接口与接口测试

**Files:**
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/include/Action.php`
- Test: `/Users/anpple/agy/unraid-lucky/tests/test-action-php.sh`

**Interfaces:**
- Consumes: `luckyctl` CLI 与 `/boot/config/plugins/unraid-lucky/unraid-lucky.cfg`
- Produces: JSON API `{"ok": bool, "message": string, "data": object}`，支持动作：
  - `status`, `check_update`, `save_apply`, `start`, `stop`, `restart`, `repair`, `install_core`, `backup`, `import_legacy`, `clear_logs`, `rescue`
  - 强制校验 `csrf_token`、配置白名单与 `EXTRA_ARGS` 安全字符过滤。

- [ ] **Step 1: 编写 PHP 接口自动化测试 `tests/test-action-php.sh`（覆盖 CSRF 拦截、非法参数/Shell 注入字符清洗、配置保存并应用、状态与日志读取、自救动作调用）（RED）**
- [ ] **Step 2: 运行 `bash tests/test-action-php.sh` 确认失败（RED）**
- [ ] **Step 3: 实现 `include/Action.php`（GREEN）**
- [ ] **Step 4: 运行 `php -l` 与 `bash tests/test-action-php.sh` 确认全部通过（GREEN）**
- [ ] **Step 5: Git 提交 Task 3**

---

### Task 4: `Lucky.page` 现代自适应控制面板与紧急自救中心

**Files:**
- Create: `/Users/anpple/agy/unraid-lucky/src/usr/local/emhttp/plugins/unraid-lucky/Lucky.page`
- Test: `/Users/anpple/agy/unraid-lucky/tests/test-page.sh`

**Interfaces:**
- Consumes: `include/Action.php`, `unraid-lucky.png`, `/var/local/emhttp/var.ini` (`csrf_token`)
- Produces: Unraid `Settings -> Network Services -> Lucky` 页面（首行 `Menu="NetworkServices"`，自适应明暗色主题，原生 `<dialog>` 二次确认与实时改端口弹窗，核心变体切换、自救中心、备份列表与双日志切换工作台）。

- [ ] **Step 1: 编写 `tests/test-page.sh`（校验 `.page` 头部首行 `Menu="NetworkServices"`、提取 PHP 段通过 `php -l` 并渲染 HTML 验证关键 DOM ID、`<dialog>` 确认框与无外部失效 CDN 依赖）（RED）**
- [ ] **Step 2: 运行 `bash tests/test-page.sh` 确认失败（RED）**
- [ ] **Step 3: 实现 `Lucky.page`（GREEN）**
- [ ] **Step 4: 运行 `bash tests/test-page.sh` 确认通过（GREEN）**
- [ ] **Step 5: Git 提交 Task 4**

---

### Task 5: 确定性打包脚本 `build.sh`、`.plg` 清单、文档、CI 与真实上游连通验证

**Files:**
- Create: `/Users/anpple/agy/unraid-lucky/build.sh`
- Create: `/Users/anpple/agy/unraid-lucky/README.md`
- Create: `/Users/anpple/agy/unraid-lucky/.github/workflows/ci.yml`
- Create: `/Users/anpple/agy/unraid-lucky/dist/unraid-lucky.plg` (generated by `build.sh`)
- Create: `/Users/anpple/agy/unraid-lucky/dist/unraid-lucky-<ver>-x86_64-1.txz` (generated by `build.sh`)
- Test: `/Users/anpple/agy/unraid-lucky/tests/test-build.sh`

**Interfaces:**
- Consumes: `src/**`, `VERSION`, `assets/unraid-lucky.png`
- Produces: 确定性 `.txz`（零 `.DS_Store` / `._*` AppleDouble 污染，两次构建 SHA-256 完全一致）、合法 XML `dist/unraid-lucky.plg`、完整中英文档与 GitHub Actions CI 工作流。

- [ ] **Step 1: 编写 `tests/test-build.sh`（验证 `build.sh` 连续运行两次生成的 `.txz` SHA-256 完全一致、包内不含 `._*`/`.DS_Store`、`xmllint --noout dist/unraid-lucky.plg` 通过、内嵌 Base64 解码与 SHA-256 一致、并且实测 `luckyctl check-update` 对真实上游 `release.66666.host` 解析成功）（RED）**
- [ ] **Step 2: 运行 `bash tests/test-build.sh` 确认失败（RED）**
- [ ] **Step 3: 实现 `build.sh`、`README.md`、`.github/workflows/ci.yml` 并构建 `dist/` 产物（GREEN）**
- [ ] **Step 4: 运行全量测试套件（`test-metadata.sh`、`test-luckyctl.sh`、`test-action-php.sh`、`test-page.sh`、`test-build.sh`）确认 100% 通过（GREEN）**
- [ ] **Step 5: Git 提交并创建公开仓库 `anpplex/unraid-lucky` 推送交付**
