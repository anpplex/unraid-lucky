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

# 4. Verify the .plg downloads the exact .txz by URL, pinned with its SHA-256, and embeds no package
python3 - "$PLG" "$SHA1" "$(basename "$TXZ")" <<'PY'
import sys
import xml.etree.ElementTree as ET

expected_sha, pkg_name = sys.argv[2], sys.argv[3]
files = ET.parse(sys.argv[1]).getroot().findall("FILE")
assert not [f for f in files if f.get("Type") == "base64"], ".plg still embeds a base64 payload"
downloads = [f for f in files if f.find("URL") is not None]
assert len(downloads) == 1, f"Expected one downloaded <FILE>, found {len(downloads)}"
pkg = downloads[0]
assert pkg.get("Name") == f"/boot/config/plugins/unraid-lucky/{pkg_name}", f"Unexpected Name: {pkg.get('Name')}"
assert (pkg.get("Run") or "").startswith("upgradepkg"), "Downloaded package is not installed with upgradepkg"
url = pkg.findtext("URL").strip()
assert url.endswith(f"/main/dist/{pkg_name}"), f"URL does not point at the built package: {url}"
sha = (pkg.findtext("SHA256") or "").strip()
assert sha == expected_sha, f"<SHA256> mismatch: {sha} != {expected_sha}"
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
