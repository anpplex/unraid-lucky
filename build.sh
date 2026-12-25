#!/usr/bin/env bash
set -euo pipefail

NAME="unraid-lucky"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION="${VERSION:-$(tr -d '[:space:]' < "${ROOT}/VERSION")}"
ARCH="x86_64"
BUILD="1"
AUTHOR="APEX"
REPO_SLUG="${REPO_SLUG:-anpplex/unraid-lucky}"
RAW_BASE="https://raw.githubusercontent.com/${REPO_SLUG}/main"
PLUGIN_URL="${RAW_BASE}/dist/${NAME}.plg"
LOGO_URL="${RAW_BASE}/assets/${NAME}.png"
SUPPORT_URL="https://github.com/${REPO_SLUG}/issues"
OVERVIEW="Lucky / Wanji (万吉) native network toolbox plugin for Unraid."
DESCRIPTION="Lucky for Unraid by APEX. A lightweight native Unraid plugin for gdy666/lucky (supporting both standard Lucky and full-featured Wanji editions) with SHA-256 verified official mirror downloads, automatic appdata persistence, graceful array shutdown, configuration snapshots, and one-click emergency self-rescue controls."

SRC_DIR="${ROOT}/src"
BUILD_DIR="${ROOT}/build"
PKG_DIR="${BUILD_DIR}/pkg"
DIST_DIR="${ROOT}/dist"
PKG_FILE="${NAME}-${VERSION}-${ARCH}-${BUILD}.txz"
PLG_FILE="${NAME}.plg"

rm -rf "${BUILD_DIR}"
mkdir -p "${PKG_DIR}/install" "${DIST_DIR}"
cp -R "${SRC_DIR}/." "${PKG_DIR}/"
find "${PKG_DIR}" \( -name '.DS_Store' -o -name '._*' \) -delete

cat > "${PKG_DIR}/install/slack-desc" <<EOF_DESC
            |-----handy-ruler------------------------------------------------------|
${NAME}: ${NAME} (Lucky / Wanji network toolbox for Unraid)
${NAME}:
${NAME}: ${OVERVIEW}
${NAME}: Supports DDNS, reverse proxy, port forwarding, STUN, ACME SSL,
${NAME}: WebDAV/FileBrowser/Rclone, Coraza WAF, Cloudflared, and FRP.
${NAME}: Downloads upstream cores on demand into appdata with SHA-256 checks.
${NAME}:
${NAME}: Author: ${AUTHOR}
${NAME}: Repository: https://github.com/${REPO_SLUG}
${NAME}:
${NAME}:
EOF_DESC

cat > "${PKG_DIR}/install/doinst.sh" <<'EOF_DOINST'
#!/bin/sh
chmod 0755 /usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl 2>/dev/null || true
chmod 0755 /usr/local/emhttp/plugins/unraid-lucky/event/started 2>/dev/null || true
chmod 0755 /usr/local/emhttp/plugins/unraid-lucky/event/stopping_svcs 2>/dev/null || true
chmod 0755 /etc/rc.d/rc.unraid-lucky 2>/dev/null || true
if [ ! -e /etc/rc.d/rc.lucky ] || [ -L /etc/rc.d/rc.lucky ]; then
  ln -sf /etc/rc.d/rc.unraid-lucky /etc/rc.d/rc.lucky 2>/dev/null || true
fi
mkdir -p /boot/config/plugins/unraid-lucky
if [ ! -f /boot/config/plugins/unraid-lucky/unraid-lucky.cfg ] && [ -f /usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg ]; then
  cp /usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg /boot/config/plugins/unraid-lucky/unraid-lucky.cfg
fi
exit 0
EOF_DOINST

chmod 0755 \
  "${PKG_DIR}/etc/rc.d/rc.unraid-lucky" \
  "${PKG_DIR}/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl" \
  "${PKG_DIR}/usr/local/emhttp/plugins/unraid-lucky/event/started" \
  "${PKG_DIR}/usr/local/emhttp/plugins/unraid-lucky/event/stopping_svcs" \
  "${PKG_DIR}/install/doinst.sh"

rm -f "${DIST_DIR}/${NAME}-"*-"${ARCH}-${BUILD}.txz"

# Build bit-for-bit deterministic .txz across macOS & Linux without AppleDouble metadata
python3 - "${PKG_DIR}" "${DIST_DIR}/${PKG_FILE}" <<'PY'
import io, lzma, os, stat, sys, tarfile

pkg_dir, out_txz = sys.argv[1], sys.argv[2]
exec_relpaths = {
    "etc/rc.d/rc.unraid-lucky",
    "install/doinst.sh",
    "usr/local/emhttp/plugins/unraid-lucky/event/started",
    "usr/local/emhttp/plugins/unraid-lucky/event/stopping_svcs",
    "usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl",
}

entries = []
for root, dirs, files in os.walk(pkg_dir):
    dirs[:] = sorted(d for d in dirs if d != ".DS_Store" and not d.startswith("._"))
    files = sorted(f for f in files if f != ".DS_Store" and not f.startswith("._"))
    rel_root = os.path.relpath(root, pkg_dir)
    if rel_root != ".":
        entries.append((rel_root.replace(os.sep, "/"), True, os.path.join(root)))
    for f in files:
        full = os.path.join(root, f)
        rel = os.path.relpath(full, pkg_dir).replace(os.sep, "/")
        entries.append((rel, False, full))

entries.sort(key=lambda item: item[0])

tar_buf = io.BytesIO()
with tarfile.open(fileobj=tar_buf, mode="w", format=tarfile.GNU_FORMAT) as tf:
    for rel, is_dir, full in entries:
        ti = tarfile.TarInfo(name=rel + ("/" if is_dir else ""))
        ti.uid = 0
        ti.gid = 0
        ti.uname = "root"
        ti.gname = "root"
        ti.mtime = 0
        if is_dir:
            ti.type = tarfile.DIRTYPE
            ti.mode = 0o755
            tf.addfile(ti)
        else:
            with open(full, "rb") as fh:
                data = fh.read()
            ti.type = tarfile.REGTYPE
            ti.size = len(data)
            ti.mode = 0o755 if rel in exec_relpaths else 0o644
            tf.addfile(ti, io.BytesIO(data))

compressed = lzma.compress(tar_buf.getvalue(), format=lzma.FORMAT_XZ, preset=6)
with open(out_txz, "wb") as out_fh:
    out_fh.write(compressed)
PY

read -r SHA256 BASE64_PATH < <(python3 - "${DIST_DIR}/${PKG_FILE}" "${BUILD_DIR}/pkg.b64" <<'PY'
import base64, hashlib, sys, textwrap
raw = open(sys.argv[1], "rb").read()
sha = hashlib.sha256(raw).hexdigest()
b64 = "\n".join(textwrap.wrap(base64.b64encode(raw).decode("ascii"), 76))
open(sys.argv[2], "w", encoding="utf-8").write(b64)
print(sha, sys.argv[2])
PY
)
BASE64_CONTENT="$(cat "${BASE64_PATH}")"

cat > "${DIST_DIR}/${PLG_FILE}" <<EOF_PLG
<?xml version='1.0' standalone='yes'?>
<!DOCTYPE PLUGIN [
<!ENTITY name        "${NAME}">
<!ENTITY author      "${AUTHOR}">
<!ENTITY version     "${VERSION}">
<!ENTITY packageFile "${PKG_FILE}">
<!ENTITY pluginLOC   "/boot/config/plugins/&name;">
<!ENTITY pluginURL   "${PLUGIN_URL}">
<!ENTITY supportURL  "${SUPPORT_URL}">
<!ENTITY logoURL     "${LOGO_URL}">
]>
<PLUGIN name="&name;"
        author="&author;"
        version="&version;"
        launch="Settings/Lucky"
        icon="unraid-lucky.png"
        pluginURL="&pluginURL;"
        support="&supportURL;"
        min="6.9.0">

<Icon>&logoURL;</Icon>
<Overview>${OVERVIEW}</Overview>
<Description>${DESCRIPTION}</Description>

<CHANGES>
### 2026.12.25.2
- Fix Unraid 7.x WebGUI status error caused by double CSRF verification after local_prepend.php unsets the POST csrf_token field.
- Prevent failed API responses from rendering empty state as "core not installed" / "service stopped", and surface real status read errors directly in the panel.
- Add right padding to select inputs so Unraid theme dropdown arrows do not crowd option labels.

### 2026.12.25.1
- Initial open-source release of unraid-lucky by APEX.
- Support both Standard Lucky and full-featured Wanji (万吉) core variants with shared persistent configuration.
- Resolve latest v3 releases directly from official Lucky mirrors (release.66666.host / lucky666.cn) with GitHub fallback and strict SHA-256 + ELF64 verification.
- Automatically select /mnt/user/appdata/unraid-lucky to protect the Unraid USB boot flash drive, with seamless boot-to-appdata migration.
- Add stopping_svcs hook for graceful daemon shutdown so Lucky never blocks Unraid array stop.
- Provide modern adaptive light/dark Settings UI, configuration snapshots, and one-click official -r* emergency self-rescue controls.
</CHANGES>

<FILE Run="/bin/bash">
<INLINE>
mkdir -p &pluginLOC;
for old_pkg in &pluginLOC;/&name;-*.txz; do
  [ -e "\$old_pkg" ] || continue
  [ "\$(basename "\$old_pkg")" = "&packageFile;" ] || rm -f "\$old_pkg"
done
exit 0
</INLINE>
</FILE>

<FILE Name="&pluginLOC;/&packageFile;" Type="base64">
<INLINE>
${BASE64_CONTENT}
</INLINE>
</FILE>

<FILE Run="/bin/bash">
<INLINE>
set -e
ACTUAL_SHA=""
if command -v sha256sum >/dev/null 2>&amp;1; then
  ACTUAL_SHA="\$(sha256sum "&pluginLOC;/&packageFile;" | awk '{print tolower(\$1)}')"
elif command -v shasum >/dev/null 2>&amp;1; then
  ACTUAL_SHA="\$(shasum -a 256 "&pluginLOC;/&packageFile;" | awk '{print tolower(\$1)}')"
fi
if [ -n "\$ACTUAL_SHA" ] &amp;&amp; [ "\$ACTUAL_SHA" != "${SHA256}" ]; then
  echo "ERROR: SHA-256 mismatch for &pluginLOC;/&packageFile;" >&amp;2
  rm -f "&pluginLOC;/&packageFile;"
  exit 1
fi
upgradepkg --install-new --reinstall "&pluginLOC;/&packageFile;"
echo "${SHA256}  &pluginLOC;/&packageFile;" > &pluginLOC;/package.sha256
if grep -q '^fsState="Started"' /var/local/emhttp/var.ini 2>/dev/null; then
  /usr/local/emhttp/plugins/&name;/scripts/luckyctl autostart >/var/log/unraid-lucky-install.log 2>&amp;1 &amp;
fi
echo ""
echo "----------------------------------------------------"
echo " &name; (&version;) has been installed."
echo " Open Settings -> Network Services -> Lucky."
echo "----------------------------------------------------"
echo ""
exit 0
</INLINE>
</FILE>

<FILE Run="/bin/bash" Method="remove">
<INLINE>
set +e
/usr/local/emhttp/plugins/&name;/scripts/luckyctl stop >/dev/null 2>&amp;1 || true
rm -f /etc/cron.d/&name;
if [ -L /etc/rc.d/rc.lucky ] &amp;&amp; [ "\$(readlink /etc/rc.d/rc.lucky 2>/dev/null)" = "/etc/rc.d/rc.unraid-lucky" ]; then
  rm -f /etc/rc.d/rc.lucky
fi
if [ -L /usr/local/sbin/lucky ] &amp;&amp; [ "\$(readlink /usr/local/sbin/lucky 2>/dev/null)" = "/usr/local/sbin/lucky-unraid" ]; then
  rm -f /usr/local/sbin/lucky
fi
rm -f /usr/local/sbin/lucky-unraid
removepkg &name; >/dev/null 2>&amp;1 || true
rm -rf /usr/local/emhttp/plugins/&name;
rm -f /etc/rc.d/rc.unraid-lucky
rm -f &pluginLOC;/&name;-*.txz &pluginLOC;/package.sha256
echo ""
echo "----------------------------------------------------"
echo " &name; has been removed."
echo " Persistent data in appdata and /boot/config/plugins/&name;/unraid-lucky.cfg were preserved."
echo "----------------------------------------------------"
echo ""
exit 0
</INLINE>
</FILE>

</PLUGIN>
EOF_PLG

rm -rf "${BUILD_DIR}"

printf 'Built %s\n' "${DIST_DIR}/${PKG_FILE}"
printf 'Built %s\n' "${DIST_DIR}/${PLG_FILE}"
printf 'SHA256 %s\n' "${SHA256}"
