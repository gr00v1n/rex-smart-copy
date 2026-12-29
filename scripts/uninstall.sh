#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
REMOVE_EMPTY=0

usage() {
  cat <<'EOF'
Usage: uninstall.sh [--dry-run] [--remove-empty]

Removes only the rex-smart-copy managed block from Rex's init.lua.
Creates a backup snapshot before modifying init.lua, then validates and reloads Rex config.

Options:
  --dry-run       Show planned changes without modifying files or reloading
  --remove-empty  Remove init.lua if removing the block leaves it empty/whitespace-only
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --remove-empty)
      REMOVE_EMPTY=1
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

if [[ -n "${REX_CONFIG:-}" ]]; then
  CONFIG_PATH="$REX_CONFIG"
else
  CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
  CONFIG_PATH="$CONFIG_DIR/init.lua"
fi
CONFIG_DIR="$(dirname "$CONFIG_PATH")"

BEGIN_MARKER="-- >>> rex-smart-copy begin"
END_MARKER="-- <<< rex-smart-copy end"

if [[ ! -f "$CONFIG_PATH" ]]; then
  echo "Config file does not exist ($CONFIG_PATH); nothing to uninstall."
  exit 0
fi

# Check whether any prior install recorded that init.lua was originally absent.
ORIGINALLY_ABSENT=0
if compgen -G "$CONFIG_DIR/backups/smart-copy-*/init.lua.absent" >/dev/null 2>&1; then
  ORIGINALLY_ABSENT=1
fi

INSPECT_RESULT="$(python3 - "$CONFIG_PATH" "$BEGIN_MARKER" "$END_MARKER" <<'PY'
import sys

config_path, begin_marker, end_marker = sys.argv[1:4]
with open(config_path, "r", encoding="utf-8") as f:
    lines = f.read().splitlines(keepends=False)

begins = [i for i, line in enumerate(lines) if line.strip() == begin_marker]
ends = [i for i, line in enumerate(lines) if line.strip() == end_marker]

if not begins and not ends:
    print("ABSENT")
    sys.exit(0)
if len(begins) != 1 or len(ends) != 1 or ends[0] <= begins[0]:
    sys.stderr.write(
        "Error: malformed or duplicate rex-smart-copy markers in init.lua; aborting without changes.\n"
    )
    sys.exit(3)

b, e = begins[0], ends[0]
new_lines = lines[:b] + lines[e + 1:]
# Clean up a single blank separator line immediately adjacent to the removed block.
if b > 0 and b <= len(new_lines) and b - 1 < len(new_lines) and new_lines[b - 1].strip() == "":
    if b == len(new_lines) or new_lines[b].strip() == "":
        del new_lines[b - 1]
rem = "\n".join(new_lines)
if rem.strip() == "":
    print("EMPTY")
else:
    print("NONEMPTY")
PY
)"

if [[ "$INSPECT_RESULT" == "ABSENT" ]]; then
  echo "No rex-smart-copy managed block found in $CONFIG_PATH; leaving file untouched."
  exit 0
fi

WILL_DELETE=0
if [[ "$INSPECT_RESULT" == "EMPTY" && ( "$REMOVE_EMPTY" -eq 1 || "$ORIGINALLY_ABSENT" -eq 1 ) ]]; then
  WILL_DELETE=1
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  if [[ "$WILL_DELETE" -eq 1 ]]; then
    echo "DRY RUN: would back up and remove managed block from $CONFIG_PATH, then delete empty file."
  else
    echo "DRY RUN: would back up and remove only the managed block from $CONFIG_PATH."
  fi
  exit 0
fi

TS="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$CONFIG_DIR/backups/smart-copy-uninstall-$TS"
if [[ -e "$BACKUP_DIR" ]]; then
  BACKUP_DIR="${BACKUP_DIR}-$$"
fi
mkdir -p "$BACKUP_DIR"
cp -p "$CONFIG_PATH" "$BACKUP_DIR/init.lua"
echo "Backup saved  : $BACKUP_DIR"

if [[ "$WILL_DELETE" -eq 1 ]]; then
  rm -f "$CONFIG_PATH"
  echo "Removed empty init.lua (it was originally absent or --remove-empty was specified)."
else
  TMP_FILE="$(mktemp "$CONFIG_DIR/.init.lua.smart-copy.XXXXXX")"
  trap 'rm -f "$TMP_FILE"' EXIT
  python3 - "$CONFIG_PATH" "$TMP_FILE" "$BEGIN_MARKER" "$END_MARKER" <<'PY'
import sys

config_path, tmp_path, begin_marker, end_marker = sys.argv[1:5]
with open(config_path, "r", encoding="utf-8") as f:
    lines = f.read().splitlines(keepends=False)

b = [i for i, line in enumerate(lines) if line.strip() == begin_marker][0]
e = [i for i, line in enumerate(lines) if line.strip() == end_marker][0]
new_lines = lines[:b] + lines[e + 1:]
if b > 0 and b <= len(new_lines) and b - 1 < len(new_lines) and new_lines[b - 1].strip() == "":
    if b == len(new_lines) or new_lines[b].strip() == "":
        del new_lines[b - 1]
rem = "\n".join(new_lines)
out = (rem + "\n") if rem.strip() != "" else ""
with open(tmp_path, "w", encoding="utf-8") as f:
    f.write(out)
PY
  ORIG_MODE="$(stat -f '%Lp' "$CONFIG_PATH" 2>/dev/null || echo 644)"
  chmod "$ORIG_MODE" "$TMP_FILE"
  mv "$TMP_FILE" "$CONFIG_PATH"
  echo "Removed rex-smart-copy managed block from $CONFIG_PATH."
fi

if command -v rex >/dev/null 2>&1; then
  echo "Running: rex config check"
  if ! rex config check; then
    echo "Error: rex config check failed; rolling back." >&2
    cp -p "$BACKUP_DIR/init.lua" "$CONFIG_PATH"
    exit 1
  fi
  echo "Running: rex config reload"
  if ! rex config reload; then
    echo "Error: rex config reload failed. Backup is preserved at: $BACKUP_DIR" >&2
    exit 1
  fi
else
  echo "Warning: 'rex' CLI not found; skipped config check and reload." >&2
fi

echo "Uninstalled Rex Smart Copy successfully."
