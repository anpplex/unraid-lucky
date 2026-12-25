#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PAGE="$ROOT/src/usr/local/emhttp/plugins/unraid-lucky/Lucky.page"

[[ -f "$PAGE" ]] || { echo "FAIL: $PAGE missing" >&2; exit 1; }

# 1. First line MUST be Menu="NetworkServices" for Unraid Favorites & navigation compatibility
FIRST_LINE="$(head -n 1 "$PAGE")"
[[ "$FIRST_LINE" == 'Menu="NetworkServices"' ]] || {
  echo "FAIL: first line of Lucky.page must be Menu=\"NetworkServices\", got '$FIRST_LINE'" >&2
  exit 1
}

grep -q '^Title="Lucky"$' "$PAGE" || { echo "FAIL: missing Title=\"Lucky\"" >&2; exit 1; }
grep -q '^Icon="unraid-lucky.png"$' "$PAGE" || { echo "FAIL: missing Icon=\"unraid-lucky.png\"" >&2; exit 1; }
grep -q '^Type="php"$' "$PAGE" || { echo "FAIL: missing Type=\"php\"" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 2. Extract PHP/HTML body after `---` divider and lint + render with php CLI
awk 'found { print } /^---$/ { found = 1 }' "$PAGE" > "$TMP_DIR/page_body.php"
php -l "$TMP_DIR/page_body.php" >/dev/null

mkdir -p "$TMP_DIR/root/var/local/emhttp" "$TMP_DIR/root/boot/config/plugins/unraid-lucky"
echo 'csrf_token="render-csrf-999"' > "$TMP_DIR/root/var/local/emhttp/var.ini"

HTML="$(LUCKY_ROOT_PREFIX="$TMP_DIR/root" php "$TMP_DIR/page_body.php")"

for token in \
  'id="lucky-app"' \
  '/plugins/unraid-lucky/unraid-lucky.png' \
  '/plugins/unraid-lucky/include/Action.php' \
  'render-csrf-999' \
  'name="VARIANT"' \
  'value="wanji"' \
  'data-rescue="unlock"' \
  'data-rescue="reset-user"' \
  'data-rescue="cancel-safe-url"' \
  'data-rescue="disable-2fa"' \
  'data-rescue="allow-internet"' \
  'data-rescue="set-http-port"' \
  '<dialog id="lk-dialog"' \
  'aria-labelledby="lk-dialog-title"' \
  '!Array.isArray(parsed.data)' \
  '状态读取失败'; do
  if [[ "$HTML" != *"$token"* ]]; then
    echo "FAIL: rendered Lucky.page missing expected token: $token" >&2
    exit 1
  fi
done

# Ensure native <dialog> follows Modern Web Guidance (no redundant role="dialog" or aria-modal)
if [[ "$HTML" == *'role="dialog"'* || "$HTML" == *'aria-modal='* ]]; then
  echo "FAIL: native <dialog> should not carry redundant role=\"dialog\" or aria-modal" >&2
  exit 1
fi

echo "PASS: test-page"
