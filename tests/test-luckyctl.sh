#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CTL="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl"
RC="$ROOT/src/etc/rc.d/rc.unraid-lucky"
EV_STARTED="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/event/started"
EV_STOPPING="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/event/stopping_svcs"

TMP_DIR="$(mktemp -d)"
SERVER_PID=""
cleanup() {
  if [[ -n "$SERVER_PID" ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
  fi
  if [[ -x "$CTL" && -d "$TMP_DIR/root" ]]; then
    LUCKY_ROOT_PREFIX="$TMP_DIR/root" "$CTL" stop >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

[[ -x "$CTL" ]] || { echo "FAIL: $CTL missing or not executable" >&2; exit 1; }
[[ -x "$RC" ]] || { echo "FAIL: $RC missing or not executable" >&2; exit 1; }
[[ -x "$EV_STARTED" ]] || { echo "FAIL: $EV_STARTED missing or not executable" >&2; exit 1; }
[[ -x "$EV_STOPPING" ]] || { echo "FAIL: $EV_STOPPING missing or not executable" >&2; exit 1; }

SANDBOX="$TMP_DIR/root"
MIRROR_ROOT="$TMP_DIR/mirror"
mkdir -p \
  "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/default" \
  "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/scripts" \
  "$SANDBOX/boot/config/plugins/unraid-lucky" \
  "$SANDBOX/usr/local/sbin" \
  "$SANDBOX/var/run" \
  "$SANDBOX/var/log" \
  "$SANDBOX/etc/cron.d" \
  "$MIRROR_ROOT"

cp "$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg" \
   "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg"
cp "$CTL" "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl"

# Pick two free TCP ports (one for mock mirror HTTP server, one for mock lucky web port)
read -r MIRROR_PORT LUCKY_PORT < <(python3 - <<'PY'
import socket
ports = []
socks = []
for _ in range(2):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    ports.append(str(s.getsockname()[1]))
    socks.append(s)
for s in socks:
    s.close()
print(" ".join(ports))
PY
)

# Build mock upstream release tree (CRLF checksums.txt + script binaries + real ELF64 binary + tampered package)
python3 - "$MIRROR_ROOT" "$LUCKY_PORT" <<'PY'
import hashlib, io, json, os, sys, tarfile

root = sys.argv[1]
default_port = sys.argv[2]

script_body = f"""#!/usr/bin/env python3
import http.server, os, signal, socketserver, sys, time

args = sys.argv[1:]
cd_dir = "."
if "-cd" in args:
    idx = args.index("-cd")
    if idx + 1 < len(args):
        cd_dir = args[idx + 1]
os.makedirs(cd_dir, exist_ok=True)

# Record rescue calls if any -r* flag is present
rescue_flags = [a for a in args if a.startswith("-r")]
if rescue_flags:
    idx = args.index(rescue_flags[0])
    tail = args[idx:]
    with open(os.path.join(cd_dir, "rescue.calls"), "a", encoding="utf-8") as fh:
        fh.write(" ".join(tail) + "\\n")
    print("RESCUE_OK:" + " ".join(tail))
    sys.exit(0)

port = int(os.environ.get("MOCK_LUCKY_PORT", "{default_port}"))
with open(os.path.join(cd_dir, "lucky_base.lkcf"), "a", encoding="utf-8") as fh:
    fh.write("")

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"lucky-ok")
    def log_message(self, *a):
        pass

socketserver.TCPServer.allow_reuse_address = True
httpd = socketserver.TCPServer(("127.0.0.1", port), Handler)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
httpd.serve_forever()
""".encode("utf-8")

def make_tar(path, payload):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with tarfile.open(path, "w:gz") as tf:
        ti = tarfile.TarInfo("lucky")
        ti.size = len(payload)
        ti.mode = 0o755
        tf.addfile(ti, io.BytesIO(payload))
    return hashlib.sha256(open(path, "rb").read()).hexdigest()

# Backup mirror holds valid v3.7.1, v3.8.1 (lucky + wanji), v3.10.0beta (lucky + wanji)
backup = os.path.join(root, "backup")
os.makedirs(backup, exist_ok=True)
with open(os.path.join(backup, "index.html"), "w", encoding="utf-8") as f:
    f.write('<a href="v3.7.1/">v3.7.1/</a><a href="v3.8.1/">v3.8.1/</a><a href="v3.10.0beta/">v3.10.0beta/</a>')

for rel, ver in [("v3.7.1", "3.7.1"), ("v3.8.1", "3.8.1"), ("v3.10.0beta", "3.10.0")]:
    rdir = os.path.join(backup, rel)
    os.makedirs(rdir, exist_ok=True)
    with open(os.path.join(rdir, "index.html"), "w", encoding="utf-8") as f:
        f.write(f'<a href="{ver}_lucky/">{ver}_lucky/</a><a href="{ver}_wanji/">{ver}_wanji/</a>')
    for variant, suffix in [("lucky", ""), ("wanji", "_wanji")]:
        pdir = os.path.join(rdir, f"{ver}_{variant}")
        fname = f"lucky_{ver}_Linux_x86_64{suffix}.tar.gz"
        sha = make_tar(os.path.join(pdir, fname), script_body)
        # Deliberately write CRLF line endings like official release.66666.host
        with open(os.path.join(pdir, "checksums.txt"), "wb") as cf:
            cf.write(f"{sha}  {fname}\r\n".encode("utf-8"))

# Tampered mirror (bad checksum)
tampered = os.path.join(root, "tampered", "v3.8.1", "3.8.1_lucky")
os.makedirs(tampered, exist_ok=True)
with open(os.path.join(root, "tampered", "index.html"), "w", encoding="utf-8") as f:
    f.write('<a href="v3.8.1/">v3.8.1/</a>')
with open(os.path.join(root, "tampered", "v3.8.1", "index.html"), "w", encoding="utf-8") as f:
    f.write('<a href="3.8.1_lucky/">3.8.1_lucky/</a>')
make_tar(os.path.join(tampered, "lucky_3.8.1_Linux_x86_64.tar.gz"), script_body)
with open(os.path.join(tampered, "checksums.txt"), "wb") as cf:
    cf.write(b"0" * 64 + b"  lucky_3.8.1_Linux_x86_64.tar.gz\r\n")

# Real ELF64 magic mirror (to test strict ELF check without LUCKY_TEST_ALLOW_SCRIPT_BIN)
elf_mirror = os.path.join(root, "elf", "v3.8.1", "3.8.1_lucky")
os.makedirs(elf_mirror, exist_ok=True)
with open(os.path.join(root, "elf", "index.html"), "w", encoding="utf-8") as f:
    f.write('<a href="v3.8.1/">v3.8.1/</a>')
with open(os.path.join(root, "elf", "v3.8.1", "index.html"), "w", encoding="utf-8") as f:
    f.write('<a href="3.8.1_lucky/">3.8.1_lucky/</a>')
elf_payload = b"\x7fELF\x02\x01\x01\x00" + b"\x00" * 120
elf_sha = make_tar(os.path.join(elf_mirror, "lucky_3.8.1_Linux_x86_64.tar.gz"), elf_payload)
with open(os.path.join(elf_mirror, "checksums.txt"), "wb") as cf:
    cf.write(f"{elf_sha}  lucky_3.8.1_Linux_x86_64.tar.gz\r\n".encode("utf-8"))

# Mock GitHub release: the wanji asset comes first with a different digest, so the lookup must match by name
gh_asset = "lucky_3.5.0_Linux_x86_64.tar.gz"
gh_sha = make_tar(os.path.join(root, "gh", "dl", "v3.5.0", gh_asset), elf_payload)
for case, digest in [("good", f"sha256:{gh_sha}"), ("bad", "sha256:" + "0" * 64), ("missing", None)]:
    release = {"tag_name": "v3.5.0", "name": "v3.5.0", "assets": [
        {"name": "lucky_3.5.0_Linux_x86_64_wanji.tar.gz", "digest": "sha256:" + "1" * 64},
        {"name": gh_asset, "digest": digest},
        {"name": "lucky_3.5.0_Linux_armv7.tar.gz", "digest": "sha256:" + "2" * 64},
    ]}
    with open(os.path.join(root, "gh", f"{case}.json"), "w", encoding="utf-8") as f:
        json.dump(release, f, indent=2)
PY

python3 -m http.server "$MIRROR_PORT" --bind 127.0.0.1 --directory "$MIRROR_ROOT" >/dev/null 2>&1 &
SERVER_PID=$!
sleep 0.5

run_ctl() {
  LUCKY_ROOT_PREFIX="$SANDBOX" \
  LUCKY_MIRRORS="http://127.0.0.1:${MIRROR_PORT}/dead-primary http://127.0.0.1:${MIRROR_PORT}/backup" \
  LUCKY_GITHUB_API="http://127.0.0.1:${MIRROR_PORT}/dead-gh" \
  LUCKY_TEST_ALLOW_SCRIPT_BIN=1 \
  MOCK_LUCKY_PORT="$LUCKY_PORT" \
  "$CTL" "$@"
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    echo "FAIL: $msg (expected '$needle')" >&2
    echo "--- actual output ---" >&2
    echo "$haystack" >&2
    exit 1
  fi
}

# 1. Before array starts (/mnt/user/appdata absent), status should fall back to boot-fallback
sed -i.bak "s/^WEB_PORT=.*/WEB_PORT=\"${LUCKY_PORT}\"/" "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg"
rm -f "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg.bak"

ST0="$(run_ctl status)"
assert_contains "$ST0" "data_mode=boot-fallback" "boot fallback before array mount"
assert_contains "$ST0" "running=no" "initially stopped"
assert_contains "$ST0" "next_action=repair" "next_action is repair when core missing"

# 2. Strict ELF64 check rejects script binary when LUCKY_TEST_ALLOW_SCRIPT_BIN is unset, and accepts real ELF64
if LUCKY_ROOT_PREFIX="$SANDBOX" LUCKY_MIRRORS="http://127.0.0.1:${MIRROR_PORT}/backup" LUCKY_GITHUB_API="http://127.0.0.1:${MIRROR_PORT}/dead" "$CTL" install-core >/dev/null 2>&1; then
  echo "FAIL: expected strict ELF64 check to reject non-ELF script binary" >&2
  exit 1
fi
LUCKY_ROOT_PREFIX="$SANDBOX" LUCKY_MIRRORS="http://127.0.0.1:${MIRROR_PORT}/elf" LUCKY_GITHUB_API="http://127.0.0.1:${MIRROR_PORT}/dead" "$CTL" install-core >/dev/null
rm -rf "$SANDBOX/boot/config/plugins/unraid-lucky/data" "$SANDBOX/usr/local/sbin/lucky-unraid"

# 2b. GitHub fallback installs only when the release digest is present and matches
run_gh() {
  LUCKY_ROOT_PREFIX="$SANDBOX" \
  LUCKY_MIRRORS="http://127.0.0.1:${MIRROR_PORT}/dead-primary" \
  LUCKY_GITHUB_API="http://127.0.0.1:${MIRROR_PORT}/gh/$1.json" \
  LUCKY_GITHUB_DL_BASE="http://127.0.0.1:${MIRROR_PORT}/gh/dl" \
  "$CTL" install-core
}
for bad_case in bad missing; do
  if run_gh "$bad_case" >/dev/null 2>&1; then
    echo "FAIL: GitHub fallback accepted a release with a ${bad_case} digest" >&2
    exit 1
  fi
  [[ ! -e "$SANDBOX/usr/local/sbin/lucky-unraid" ]] || {
    echo "FAIL: GitHub fallback installed a core with a ${bad_case} digest" >&2
    exit 1
  }
done
OUT_GH="$(run_gh good)"
assert_contains "$OUT_GH" "Installed lucky v3.5.0 (github-releases)" "GitHub fallback installs a core with a matching digest"
rm -rf "$SANDBOX/boot/config/plugins/unraid-lucky/data" "$SANDBOX/usr/local/sbin/lucky-unraid"

# 3. Install core on boot-fallback (tests primary mirror fallback -> backup mirror + CRLF checksums.txt + stable filter -> 3.8.1)
OUT_INSTALL="$(run_ctl install-core)"
ST1="$(run_ctl status)"
assert_contains "$ST1" "core_version=3.8.1" "stable channel picked 3.8.1 over 3.7.1 and 3.10.0beta"
assert_contains "$ST1" "core_variant=lucky" "default variant lucky installed"

# Seed a user config file in boot-fallback before mounting /mnt/user/appdata
echo "seed=from-boot" > "$SANDBOX/boot/config/plugins/unraid-lucky/data/config/user-rule.lkcf"

# 4. Simulate Unraid array start (/mnt/user/appdata becomes writable) -> verify auto-migration from boot-fallback to array-appdata
mkdir -p "$SANDBOX/mnt/user/appdata"
ST2="$(run_ctl status)"
assert_contains "$ST2" "data_mode=array-appdata" "switched to array-appdata after array mount"
assert_contains "$ST2" "data_dir=$SANDBOX/mnt/user/appdata/unraid-lucky" "data_dir points to array appdata"
[[ -f "$SANDBOX/mnt/user/appdata/unraid-lucky/config/user-rule.lkcf" ]] || {
  echo "FAIL: config was not migrated from boot-fallback to array-appdata" >&2
  exit 1
}
[[ -x "$SANDBOX/mnt/user/appdata/unraid-lucky/core/lucky" ]] || {
  echo "FAIL: core binary was not migrated from boot-fallback to array-appdata" >&2
  exit 1
}

# 5. Reject tampered SHA-256 package without clobbering working binary
if LUCKY_ROOT_PREFIX="$SANDBOX" LUCKY_MIRRORS="http://127.0.0.1:${MIRROR_PORT}/tampered" LUCKY_GITHUB_API="http://127.0.0.1:${MIRROR_PORT}/dead" LUCKY_TEST_ALLOW_SCRIPT_BIN=1 "$CTL" install-core >/dev/null 2>&1; then
  echo "FAIL: tampered SHA-256 archive should have been rejected" >&2
  exit 1
fi
[[ -x "$SANDBOX/mnt/user/appdata/unraid-lucky/core/lucky" ]] || {
  echo "FAIL: existing core binary lost after failed update" >&2
  exit 1
}

# 6. Switch variant to wanji + beta channel -> verify config backup snapshot & seamless shared config
sed -i.bak 's/^VARIANT=.*/VARIANT="wanji"/; s/^CHANNEL=.*/CHANNEL="beta"/' "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg"
rm -f "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg.bak"
run_ctl install-core >/dev/null
ST3="$(run_ctl status)"
assert_contains "$ST3" "core_variant=wanji" "switched variant to wanji"
assert_contains "$ST3" "core_version=3.10.0" "beta channel resolved v3.10.0beta core 3.10.0"
assert_contains "$ST3" "backup_count=1" "automatic config backup created before core switch"
[[ -f "$SANDBOX/mnt/user/appdata/unraid-lucky/config/user-rule.lkcf" ]] || {
  echo "FAIL: shared config lost after switching to wanji" >&2
  exit 1
}

# 7. Start service, probe backend HTTP port, and verify next_action=open + SAFE_URL composition
sed -i.bak 's|^SAFE_URL=.*|SAFE_URL="/myadmin"|' "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg"
rm -f "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg.bak"
run_ctl start >/dev/null
sleep 0.6
ST4="$(run_ctl status)"
assert_contains "$ST4" "running=yes" "service is running"
assert_contains "$ST4" "backend=yes" "HTTP backend port responded"
assert_contains "$ST4" "next_action=open" "next_action is open when running & healthy"
assert_contains "$ST4" ":${LUCKY_PORT}/myadmin" "web_url includes configured SAFE_URL"

# 8. Test all 7 emergency self-rescue operations
run_ctl rescue unlock >/dev/null
run_ctl rescue reset-user >/dev/null
run_ctl rescue disable-2fa >/dev/null
run_ctl rescue allow-internet >/dev/null
run_ctl rescue deny-internet >/dev/null
run_ctl rescue cancel-safe-url >/dev/null
NEW_PORT=$((LUCKY_PORT + 1))
run_ctl rescue set-http-port "$NEW_PORT" >/dev/null

RESCUE_LOG="$(cat "$SANDBOX/mnt/user/appdata/unraid-lucky/config/rescue.calls")"
for expected_call in \
  "-rUnlock" \
  "-rResetUser" \
  "-rDisable2FA" \
  "-rSetAllowInternetaccess true" \
  "-rSetAllowInternetaccess false" \
  "-rCancelSafeURL" \
  "-rSetHttpAdminPort ${NEW_PORT}"; do
  assert_contains "$RESCUE_LOG" "$expected_call" "rescue call $expected_call recorded"
done
grep -q '^SAFE_URL=""' "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg" || {
  echo "FAIL: cancel-safe-url did not clear SAFE_URL in cfg" >&2
  exit 1
}
grep -q "^WEB_PORT=\"${NEW_PORT}\"" "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg" || {
  echo "FAIL: set-http-port did not sync WEB_PORT in cfg" >&2
  exit 1
}

# 9. Test schedule cron generation & stopping_svcs hook (graceful array stop)
sed -i.bak 's/^UPDATE_SCHEDULE=.*/UPDATE_SCHEDULE="weekly"/' "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg"
rm -f "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg.bak"
run_ctl apply-schedule >/dev/null
[[ -f "$SANDBOX/etc/cron.d/unraid-lucky" ]] || { echo "FAIL: cron file not created for weekly schedule" >&2; exit 1; }

LUCKY_ROOT_PREFIX="$SANDBOX" "$EV_STOPPING"
ST5="$(run_ctl status)"
assert_contains "$ST5" "running=no" "stopping_svcs cleanly stopped lucky daemon"

# 10. Test legacy config import from /boot/config/plugins/lucky/luckyconf
mkdir -p "$SANDBOX/boot/config/plugins/lucky/luckyconf"
echo "legacy=1" > "$SANDBOX/boot/config/plugins/lucky/luckyconf/legacy.lkcf"
run_ctl import-legacy >/dev/null
[[ -f "$SANDBOX/mnt/user/appdata/unraid-lucky/config/legacy.lkcf" ]] || {
  echo "FAIL: import-legacy did not import files from legacy luckyconf" >&2
  exit 1
}

echo "PASS: test-luckyctl"
