#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACTION_PHP="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/include/Action.php"
CTL="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl"

[[ -f "$ACTION_PHP" ]] || { echo "FAIL: $ACTION_PHP missing" >&2; exit 1; }
php -l "$ACTION_PHP" >/dev/null

TMP_DIR="$(mktemp -d)"
cleanup() {
  if [[ -d "$TMP_DIR/root" ]]; then
    LUCKY_ROOT_PREFIX="$TMP_DIR/root" "$CTL" stop >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

SANDBOX="$TMP_DIR/root"
mkdir -p \
  "$SANDBOX/var/local/emhttp" \
  "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/default" \
  "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/scripts" \
  "$SANDBOX/boot/config/plugins/unraid-lucky" \
  "$SANDBOX/mnt/user/appdata/unraid-lucky/core" \
  "$SANDBOX/mnt/user/appdata/unraid-lucky/config" \
  "$SANDBOX/usr/local/sbin" \
  "$SANDBOX/var/run" \
  "$SANDBOX/var/log" \
  "$SANDBOX/etc/cron.d"

cat > "$SANDBOX/var/local/emhttp/var.ini" <<'EOF'
csrf_token="test-csrf-token-12345"
EOF

cp "$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg" \
   "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg"
cp "$CTL" "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl"
chmod +x "$SANDBOX/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl"

# Seed a mock script core binary so rescue & start actions can run offline
cat > "$SANDBOX/mnt/user/appdata/unraid-lucky/core/lucky" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"-r"* ]]; then
  echo "MOCK_RESCUE_OK $*"
  exit 0
fi
sleep 30
EOF
chmod +x "$SANDBOX/mnt/user/appdata/unraid-lucky/core/lucky"
cat > "$SANDBOX/mnt/user/appdata/unraid-lucky/core/metadata.env" <<'EOF'
INSTALLED_VERSION=3.8.1
INSTALLED_VARIANT=wanji
INSTALLED_CHANNEL=stable
INSTALLED_SHA256=deadbeef
INSTALLED_SOURCE=https://release.66666.host
UPDATED_AT=2026-12-25 15:00:00
EOF
echo "sample=1" > "$SANDBOX/mnt/user/appdata/unraid-lucky/config/lucky_base.lkcf"

call_api() {
  local json_post="$1"
  LUCKY_ROOT_PREFIX="$SANDBOX" LUCKY_TEST_ALLOW_SCRIPT_BIN=1 php -r '
    $_SERVER["REQUEST_METHOD"] = "POST";
    $_POST = json_decode($argv[1], true);
    require $argv[2];
  ' "$json_post" "$ACTION_PHP"
}

# 1. Invalid CSRF token must fail (when local_prepend.php is absent)
R_BAD_CSRF="$(call_api '{"action":"status","csrf_token":"wrong"}')"
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["ok"] is False and "CSRF" in d["message"], d; assert d["data"] is None or d["data"] == {}, d' "$R_BAD_CSRF"

# 1b. Simulate Unraid 7.4.1 local_prepend.php: defines csrf_terminate(), validates token, then unsets $_POST['csrf_token']
R_PREPEND_OK="$(LUCKY_ROOT_PREFIX="$SANDBOX" LUCKY_TEST_ALLOW_SCRIPT_BIN=1 php -r '
  function csrf_terminate($reason) { exit("TERMINATED:" . $reason); }
  $_SERVER["REQUEST_METHOD"] = "POST";
  $_SERVER["SCRIPT_NAME"] = "/plugins/unraid-lucky/include/Action.php";
  $_POST = ["action" => "status"];
  require $argv[1];
' "$ACTION_PHP")"
python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True, d
assert d["data"]["core_version"] == "3.8.1", d
assert d["data"]["data_mode"] == "array-appdata", d
' "$R_PREPEND_OK"

# 1c. Even if local_prepend.php is loaded, an explicit wrong csrf_token still fails
R_PREPEND_BAD="$(LUCKY_ROOT_PREFIX="$SANDBOX" LUCKY_TEST_ALLOW_SCRIPT_BIN=1 php -r '
  function csrf_terminate($reason) { exit("TERMINATED:" . $reason); }
  $_SERVER["REQUEST_METHOD"] = "POST";
  $_SERVER["SCRIPT_NAME"] = "/plugins/unraid-lucky/include/Action.php";
  $_POST = ["action" => "status", "csrf_token" => "wrong"];
  require $argv[1];
' "$ACTION_PHP")"
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["ok"] is False and "CSRF" in d["message"], d' "$R_PREPEND_BAD"

# 2. Valid status request
R_STATUS="$(call_api '{"action":"status","csrf_token":"test-csrf-token-12345"}')"
python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True, d
assert d["data"]["core_version"] == "3.8.1", d
assert d["data"]["data_mode"] == "array-appdata", d
' "$R_STATUS"

# 3. save_apply sanitizes shell injection & system paths while applying valid settings
R_SAVE="$(call_api '{
  "action":"save_apply",
  "csrf_token":"test-csrf-token-12345",
  "ENABLED":"no",
  "DATA_DIR":"/etc/shadow",
  "VARIANT":"wanji",
  "CHANNEL":"stable",
  "WEB_PORT":"16688",
  "SAFE_URL":"my-panel",
  "UPDATE_SCHEDULE":"daily",
  "AUTO_RESTART_AFTER_UPDATE":"yes",
  "EXTRA_ARGS":"-foo; rm -rf /"
}')"
python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True, d
assert d["data"]["web_port"] == "16688", d
assert d["data"]["safe_url"] == "/my-panel", d
assert d["data"]["update_schedule"] == "daily", d
' "$R_SAVE"

CFG_SAVED="$(cat "$SANDBOX/boot/config/plugins/unraid-lucky/unraid-lucky.cfg")"
[[ "$CFG_SAVED" == *'DATA_DIR="auto"'* ]] || { echo "FAIL: unsafe DATA_DIR was not reset to auto" >&2; exit 1; }
[[ "$CFG_SAVED" == *'EXTRA_ARGS=""'* ]] || { echo "FAIL: injection EXTRA_ARGS was not sanitized" >&2; exit 1; }
[[ -f "$SANDBOX/etc/cron.d/unraid-lucky" ]] || { echo "FAIL: save_apply did not apply daily cron" >&2; exit 1; }

# 4. backup & rescue actions
R_BACKUP="$(call_api '{"action":"backup","csrf_token":"test-csrf-token-12345"}')"
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["ok"] is True and int(d["data"]["backup_count"]) >= 1, d' "$R_BACKUP"

R_RESCUE_BAD="$(call_api '{"action":"rescue","rescue_op":"set-http-port","rescue_arg":"99999","csrf_token":"test-csrf-token-12345"}')"
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["ok"] is False, d' "$R_RESCUE_BAD"

R_RESCUE_OK="$(call_api '{"action":"rescue","rescue_op":"set-http-port","rescue_arg":"16699","csrf_token":"test-csrf-token-12345"}')"
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["ok"] is True and d["data"]["web_port"] == "16699", d' "$R_RESCUE_OK"

echo "PASS: test-action-php"
