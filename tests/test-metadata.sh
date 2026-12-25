#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

assert_file() {
  [[ -f "$ROOT/$1" ]] || { echo "FAIL: missing file $1" >&2; exit 1; }
}

assert_file ".gitignore"
assert_file "LICENSE"
assert_file "VERSION"
assert_file "ca_profile.xml"
assert_file "plugins/unraid-lucky.xml"
assert_file "assets/unraid-lucky.png"
assert_file "src/usr/local/emhttp/plugins/unraid-lucky/unraid-lucky.png"
assert_file "src/usr/local/emhttp/plugins/unraid-lucky/README.md"
assert_file "src/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg"

xmllint --noout "$ROOT/ca_profile.xml"
xmllint --noout "$ROOT/plugins/unraid-lucky.xml"
grep -q "<CommunityApplications>" "$ROOT/ca_profile.xml" || { echo "FAIL: ca_profile.xml missing <CommunityApplications> root" >&2; exit 1; }
grep -q "<Profile>" "$ROOT/ca_profile.xml" || { echo "FAIL: ca_profile.xml missing <Profile>" >&2; exit 1; }
grep -q "<PluginURL>https://raw.githubusercontent.com/anpplex/unraid-lucky/main/dist/unraid-lucky.plg</PluginURL>" "$ROOT/plugins/unraid-lucky.xml" || { echo "FAIL: plugins/unraid-lucky.xml PluginURL mismatch" >&2; exit 1; }
grep -q "<Support>" "$ROOT/plugins/unraid-lucky.xml" || { echo "FAIL: plugins/unraid-lucky.xml missing <Support>" >&2; exit 1; }

grep -q "MIT License" "$ROOT/LICENSE" || { echo "FAIL: LICENSE missing MIT header" >&2; exit 1; }
grep -q "gdy666/lucky" "$ROOT/README.md" || { echo "FAIL: README.md missing upstream attribution" >&2; exit 1; }

VER="$(tr -d '[:space:]' < "$ROOT/VERSION")"
[[ "$VER" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}(\.[0-9]+)?$ ]] || { echo "FAIL: invalid VERSION '$VER'" >&2; exit 1; }

CFG="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/default/unraid-lucky.cfg"
for key in ENABLED DATA_DIR VARIANT CHANNEL WEB_PORT SAFE_URL UPDATE_SCHEDULE AUTO_RESTART_AFTER_UPDATE EXTRA_ARGS; do
  grep -q "^${key}=" "$CFG" || { echo "FAIL: default cfg missing ${key}" >&2; exit 1; }
done

python3 - "$ROOT/assets/unraid-lucky.png" "$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/unraid-lucky.png" <<'PY'
import struct, sys

for path in sys.argv[1:]:
    with open(path, "rb") as f:
        data = f.read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"{path} is not a valid PNG"
    w, h = struct.unpack(">II", data[16:24])
    assert w == 256 and h == 256, f"{path} expected 256x256, got {w}x{h}"
PY

cmp -s "$ROOT/assets/unraid-lucky.png" "$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/unraid-lucky.png" || {
  echo "FAIL: asset icon and plugin icon differ" >&2
  exit 1
}

echo "PASS: test-metadata"
