#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_SH="$ROOT/build.sh"
CTL="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl"

[[ -x "$BUILD_SH" ]] || { echo "FAIL: $BUILD_SH missing or not executable" >&2; exit 1; }

VER="$(tr -d '[:space:]' < "$ROOT/VERSION")"
TXZ="$ROOT/dist/unraid-lucky-${VER}-x86_64-1.txz"
PLG="$ROOT/dist/unraid-lucky.plg"

# 1. Run build twice and verify bit-for-bit deterministic .txz & .plg SHA-256
"$BUILD_SH" >/dev/null
[[ -f "$TXZ" ]] || { echo "FAIL: missing $TXZ" >&2; exit 1; }
[[ -f "$PLG" ]] || { echo "FAIL: missing $PLG" >&2; exit 1; }
SHA1="$(shasum -a 256 "$TXZ" | awk '{print $1}')"
PLG_SHA1="$(shasum -a 256 "$PLG" | awk '{print $1}')"

sleep 1
"$BUILD_SH" >/dev/null
SHA2="$(shasum -a 256 "$TXZ" | awk '{print $1}')"
PLG_SHA2="$(shasum -a 256 "$PLG" | awk '{print $1}')"

[[ "$SHA1" == "$SHA2" ]] || { echo "FAIL: non-deterministic .txz build ($SHA1 != $SHA2)" >&2; exit 1; }
[[ "$PLG_SHA1" == "$PLG_SHA2" ]] || { echo "FAIL: non-deterministic .plg build ($PLG_SHA1 != $PLG_SHA2)" >&2; exit 1; }

# 2. Validate XML structure of dist/unraid-lucky.plg
xmllint --noout "$PLG"

# 3. Verify package contents (no AppleDouble ._* or .DS_Store, contains required entries)
ENTRIES="$(tar -tf "$TXZ")"
if echo "$ENTRIES" | grep -Eq '(^|/)\._|\.DS_Store'; then
  echo "FAIL: .txz contains macOS AppleDouble or .DS_Store files" >&2
  exit 1
fi
for expected in \
  "install/slack-desc" \
  "install/doinst.sh" \
  "etc/rc.d/rc.unraid-lucky" \
  "usr/local/emhttp/plugins/unraid-lucky/Lucky.page" \
  "usr/local/emhttp/plugins/unraid-lucky/include/Action.php" \
  "usr/local/emhttp/plugins/unraid-lucky/scripts/luckyctl" \
  "usr/local/emhttp/plugins/unraid-lucky/event/started" \
  "usr/local/emhttp/plugins/unraid-lucky/event/stopping_svcs" \
  "usr/local/emhttp/plugins/unraid-lucky/unraid-lucky.png"; do
  echo "$ENTRIES" | grep -q "$expected" || { echo "FAIL: .txz missing $expected" >&2; exit 1; }
done

# 4. Verify embedded Base64 in .plg decodes cleanly to the exact .txz SHA-256
python3 - "$PLG" "$SHA1" <<'PY'
import base64, hashlib, re, sys

plg = open(sys.argv[1], "r", encoding="utf-8").read()
expected_sha = sys.argv[2]
assert expected_sha in plg, "Expected txz SHA-256 not found in .plg"
m = re.search(r'<FILE[^>]*Type="base64"[^>]*>\s*<INLINE>\s*(.*?)\s*</INLINE>', plg, re.S)
assert m, "Could not locate Type=base64 <FILE><INLINE> package payload in .plg"
raw = base64.b64decode(m.group(1))
actual_sha = hashlib.sha256(raw).hexdigest()
assert actual_sha == expected_sha, f"Embedded b64 sha mismatch: {actual_sha} != {expected_sha}"
PY

# 5. Live upstream check (when network is available): verify luckyctl check-update resolves real official v3 release
TMP_LIVE="$(mktemp -d)"
trap 'rm -rf "$TMP_LIVE"' EXIT
mkdir -p "$TMP_LIVE/usr/local/emhttp/plugins/unraid-lucky/default" "$TMP_LIVE/boot/config/plugins/unraid-lucky"
cp "$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg" \
   "$TMP_LIVE/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg"
LIVE_OUT="$(LUCKY_ROOT_PREFIX="$TMP_LIVE" "$CTL" check-update)"
echo "$LIVE_OUT" | grep -Eq '^latest_version=[0-9]+\.[0-9]+' || {
  echo "FAIL: live check-update did not resolve valid upstream version" >&2
  echo "$LIVE_OUT" >&2
  exit 1
}

echo "PASS: test-build ($(echo "$LIVE_OUT" | tr '\n' ' '))"
