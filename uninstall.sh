#!/usr/bin/env bash
# Remove claude-mem-fix: deletes the hook script and unwires the
# SessionStart entry from ~/.claude/settings.json. Idempotent.

set -euo pipefail

HOOK_PATH="$HOME/.claude/hooks/claude-mem-watchdog.sh"
SETTINGS="$HOME/.claude/settings.json"

log() { printf '[claude-mem-fix] %s\n' "$*"; }

if [ -f "$HOOK_PATH" ]; then
    rm -f "$HOOK_PATH"
    log "removed $HOOK_PATH"
fi

if [ -f "$SETTINGS" ]; then
    HOOK_PATH_ENV="$HOOK_PATH" SETTINGS_ENV="$SETTINGS" python3 - <<'PY'
import json, os
settings_path = os.environ['SETTINGS_ENV']
hook_path = os.environ['HOOK_PATH_ENV']

with open(settings_path) as f:
    cfg = json.load(f)

session_start = cfg.get('hooks', {}).get('SessionStart', [])
new_entries = []
removed = False
for entry in session_start:
    inner = [h for h in entry.get('hooks', []) if h.get('command') != hook_path]
    if inner:
        if len(inner) != len(entry.get('hooks', [])):
            removed = True
        new_entries.append({**entry, 'hooks': inner})
    else:
        removed = True

if removed:
    if new_entries:
        cfg['hooks']['SessionStart'] = new_entries
    else:
        cfg['hooks'].pop('SessionStart', None)
        if not cfg['hooks']:
            cfg.pop('hooks', None)
    with open(settings_path, 'w') as f:
        json.dump(cfg, f, indent=2)
        f.write('\n')
    print('  unwired SessionStart hook from settings.json')
else:
    print('  hook was not wired in settings.json, nothing to remove')
PY
fi

log "done."
