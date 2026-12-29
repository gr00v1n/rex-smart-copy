#!/usr/bin/env bash
set -euo pipefail

KEY="alt+cmd+c"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: install.sh [--key <shortcut>] [--dry-run]

Installs Rex Smart Copy into Rex's init.lua using an idempotent managed block.
Creates a backup snapshot before modifying any existing config file.

Options:
  --key <shortcut>  Rex keybinding to bind (default: alt+cmd+c)
  --dry-run         Print planned changes without modifying files or reloading
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --key)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --key requires a non-empty shortcut string" >&2
        exit 2
      fi
      KEY="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# Reject characters that could break the generated Lua string literal.
if [[ ! "$KEY" =~ ^[A-Za-z0-9_+./-]+$ ]]; then
  echo "Error: invalid keybinding syntax: '$KEY'" >&2
  exit 2
fi

KEY_LOWER="$(printf '%s' "$KEY" | tr '[:upper:]' '[:lower:]')"
if [[ "$KEY_LOWER" == "shift+cmd+c" || "$KEY_LOWER" == "cmd+shift+c" ]]; then
  echo "Warning: '$KEY' conflicts with Rex's default 'pane.copy_mode.enter' shortcut." >&2
elif [[ "$KEY_LOWER" == "cmd+c" ]]; then
  echo "Warning: '$KEY' overrides native 'pane.copy'. Consider 'alt+cmd+c' instead." >&2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_PATH="$REPO_ROOT/plugin/rex_smart_copy_plugin.lua"
LUA_ROOT="$REPO_ROOT/lua"

if [[ ! -f "$PLUGIN_PATH" ]]; then
  echo "Error: plugin file not found: $PLUGIN_PATH" >&2
  exit 1
fi
if [[ ! -f "$LUA_ROOT/rex_smart_copy/unwrap.lua" ]]; then
  echo "Error: core module not found: $LUA_ROOT/rex_smart_copy/unwrap.lua" >&2
  exit 1
fi

if [[ -n "${REX_CONFIG:-}" ]]; then
  CONFIG_PATH="$REX_CONFIG"
else
  CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
  CONFIG_PATH="$CONFIG_DIR/init.lua"
fi
CONFIG_DIR="$(dirname "$CONFIG_PATH")"
SHORTCUTS_PATH="$HOME/Library/Application Support/com.superlogical.rex/Shortcuts/shortcuts.json"

BEGIN_MARKER="-- >>> rex-smart-copy begin"
END_MARKER="-- <<< rex-smart-copy end"

BLOCK="$(cat <<EOF
${BEGIN_MARKER}
do
  local plugin_path = "${PLUGIN_PATH}"
  local ok_load, plugin = pcall(dofile, plugin_path)
  if not ok_load then
    error("failed to load rex_smart_copy_plugin: " .. tostring(plugin), 0)
  end
  plugin.setup({
    key = "${KEY}",
    lua_root = "${LUA_ROOT}",
  })
end
${END_MARKER}
EOF
)"

echo "Target config : $CONFIG_PATH"
echo "Plugin file   : $PLUGIN_PATH"
echo "Lua core root : $LUA_ROOT"
echo "Keybinding    : $KEY"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "--- DRY RUN: managed block that would be installed ---"
  printf '%s\n' "$BLOCK"
  if [[ -f "$CONFIG_PATH" ]]; then
    echo "Existing init.lua detected; would back up and insert/update only the managed block."
  else
    echo "init.lua does not exist; would record init.lua.absent in backup dir and create it."
  fi
  exit 0
fi

if ! command -v rex >/dev/null 2>&1; then
  echo "Error: 'rex' CLI not found in PATH" >&2
  exit 1
fi

# Create backup directory BEFORE modifying init.lua.
TS="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$CONFIG_DIR/backups/smart-copy-$TS"
if [[ -e "$BACKUP_DIR" ]]; then
  BACKUP_DIR="${BACKUP_DIR}-$$"
fi
mkdir -p "$BACKUP_DIR"

INIT_EXISTED=0
if [[ -f "$CONFIG_PATH" ]]; then
  INIT_EXISTED=1
  cp -p "$CONFIG_PATH" "$BACKUP_DIR/init.lua"
else
  : > "$BACKUP_DIR/init.lua.absent"
fi

# Read-only safety snapshot of shortcuts.json (never modified by this script).
SHORTCUTS_SHA="absent"
if [[ -f "$SHORTCUTS_PATH" ]]; then
  cp -p "$SHORTCUTS_PATH" "$BACKUP_DIR/shortcuts.json.readonly"
  SHORTCUTS_SHA="$(shasum -a 256 "$SHORTCUTS_PATH" | awk '{print $1}')"
fi

cat > "$BACKUP_DIR/backup-meta.txt" <<EOF
timestamp_utc=$TS
config_path=$CONFIG_PATH
init_existed=$INIT_EXISTED
key=$KEY
repo_root=$REPO_ROOT
shortcuts_path=$SHORTCUTS_PATH
shortcuts_sha256=$SHORTCUTS_SHA
EOF

echo "Backup saved  : $BACKUP_DIR"

# Atomically insert or replace only the managed block.
mkdir -p "$CONFIG_DIR"
TMP_FILE="$(mktemp "$CONFIG_DIR/.init.lua.smart-copy.XXXXXX")"
cleanup_tmp() {
  rm -f "$TMP_FILE"
}
trap cleanup_tmp EXIT

python3 - "$CONFIG_PATH" "$TMP_FILE" "$BEGIN_MARKER" "$END_MARKER" "$BLOCK" <<'PY'
import os
import sys

config_path, tmp_path, begin_marker, end_marker, block = sys.argv[1:6]
block_lines = block.splitlines(keepends=False)

if os.path.exists(config_path):
    with open(config_path, "r", encoding="utf-8") as f:
        existing = f.read()
else:
    existing = None

if existing is None:
    out = block + "\n"
else:
    lines = existing.splitlines(keepends=False)
    begins = [i for i, line in enumerate(lines) if line.strip() == begin_marker]
    ends = [i for i, line in enumerate(lines) if line.strip() == end_marker]
    if len(begins) > 1 or len(ends) > 1 or len(begins) != len(ends):
        sys.stderr.write(
            "Error: malformed or duplicate rex-smart-copy markers in init.lua; aborting without changes.\n"
        )
        sys.exit(3)
    if len(begins) == 1:
        b, e = begins[0], ends[0]
        if e <= b:
            sys.stderr.write(
                "Error: rex-smart-copy end marker precedes begin marker; aborting without changes.\n"
            )
            sys.exit(3)
        new_lines = lines[:b] + block_lines + lines[e + 1:]
        out = "\n".join(new_lines) + "\n"
    else:
        if existing == "":
            out = block + "\n"
        else:
            sep = "\n\n" if not existing.endswith("\n") else "\n"
            out = existing + sep + block + "\n"

with open(tmp_path, "w", encoding="utf-8") as f:
    f.write(out)
PY

if [[ -f "$CONFIG_PATH" ]]; then
  ORIG_MODE="$(stat -f '%Lp' "$CONFIG_PATH" 2>/dev/null || echo 644)"
  chmod "$ORIG_MODE" "$TMP_FILE"
else
  chmod 644 "$TMP_FILE"
fi
mv "$TMP_FILE" "$CONFIG_PATH"

rollback() {
  echo "Rolling back init.lua from backup: $BACKUP_DIR" >&2
  if [[ "$INIT_EXISTED" -eq 1 ]]; then
    cp -p "$BACKUP_DIR/init.lua" "$CONFIG_PATH"
  else
    rm -f "$CONFIG_PATH"
  fi
}

echo "Running: rex config check"
if ! rex config check; then
  echo "Error: rex config check failed." >&2
  rollback
  exit 1
fi

echo "Running: rex config reload"
if ! rex config reload; then
  echo "Error: rex config reload failed. Backup is preserved at: $BACKUP_DIR" >&2
  exit 1
fi

echo "Installed Rex Smart Copy successfully (key: $KEY)."
echo "Rollback backup: $BACKUP_DIR"
