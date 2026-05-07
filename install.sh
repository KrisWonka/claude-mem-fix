#!/usr/bin/env bash
# One-shot installer for claude-mem-fix. Idempotent: re-running upgrades
# the watchdog script and ensures the SessionStart hook is wired exactly
# once into ~/.claude/settings.json.

set -euo pipefail

REPO_RAW="${CLAUDE_MEM_FIX_REPO:-https://raw.githubusercontent.com/KrisWonka/claude-mem-fix/main}"
HOOK_DIR="$HOME/.claude/hooks"
HOOK_PATH="$HOOK_DIR/claude-mem-watchdog.sh"
SETTINGS="$HOME/.claude/settings.json"

log() { printf '[claude-mem-fix] %s\n' "$*"; }
fail() { printf '[claude-mem-fix] error: %s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null 2>&1 || fail "curl is required"
command -v python3 >/dev/null 2>&1 || fail "python3 is required (preinstalled on macOS / most Linux)"
[ -d "$HOME/.claude" ] || fail "$HOME/.claude not found — install Claude Code first"

mkdir -p "$HOOK_DIR"

log "fetching watchdog → $HOOK_PATH"
curl -fsSL "$REPO_RAW/claude-mem-watchdog.sh" -o "$HOOK_PATH"
chmod +x "$HOOK_PATH"

log "patching $SETTINGS (idempotent)"
HOOK_PATH_ENV="$HOOK_PATH" SETTINGS_ENV="$SETTINGS" python3 - <<'PY'
import json, os, sys
settings_path = os.environ['SETTINGS_ENV']
hook_path = os.environ['HOOK_PATH_ENV']

if os.path.exists(settings_path):
    with open(settings_path) as f:
        try:
            cfg = json.load(f)
        except json.JSONDecodeError as e:
            sys.exit(f"settings.json is not valid JSON: {e}")
else:
    cfg = {}

hooks = cfg.setdefault('hooks', {})
session_start = hooks.setdefault('SessionStart', [])

already_wired = any(
    h.get('command') == hook_path
    for entry in session_start
    for h in entry.get('hooks', [])
)

if already_wired:
    print('  hook already wired, leaving settings.json untouched')
else:
    session_start.append({'hooks': [{'type': 'command', 'command': hook_path}]})
    with open(settings_path, 'w') as f:
        json.dump(cfg, f, indent=2)
        f.write('\n')
    print('  added SessionStart hook')
PY

log "done. watchdog will run on the next Claude Code session start."
log "log file: ~/.claude-mem/logs/watchdog.log"
