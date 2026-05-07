#!/usr/bin/env bash
# claude-mem maintenance hook (SessionStart).
#
# Workaround for thedotmack/claude-mem #2301: long-running worker daemons
# never call finalizeSession, so per-session pending_messages cleanup never
# fires; the worker's SDK agent pool can also wedge silently for days.
#
# Two jobs (independent, both safe to run alongside an active worker):
#
#   1. Cleanup: delete pending_messages rows in terminal states
#      ('failed' / 'processed') older than RETENTION_SECONDS.
#
#   2. Watchdog: scan today's claude-mem log for "agent pool slot" timeout
#      errors in the last WEDGE_WINDOW_MIN minutes. If at least WEDGE_COUNT
#      occurrences, kill the worker; the next claude-mem hook respawns it
#      with a clean pool.
#
# Tunables can be overridden via env vars before invocation.
# Logs to ~/.claude-mem/logs/watchdog.log.

set -u

DB="${CLAUDE_MEM_DB:-$HOME/.claude-mem/claude-mem.db}"
PID_FILE="${CLAUDE_MEM_PID_FILE:-$HOME/.claude-mem/worker.pid}"
LOG_DIR="${CLAUDE_MEM_LOG_DIR:-$HOME/.claude-mem/logs}"
LOG="$LOG_DIR/watchdog.log"
RETENTION_SECONDS="${CLAUDE_MEM_RETENTION_SECONDS:-86400}"
WEDGE_WINDOW_MIN="${CLAUDE_MEM_WEDGE_WINDOW_MIN:-10}"
WEDGE_COUNT="${CLAUDE_MEM_WEDGE_COUNT:-3}"

[ -f "$DB" ] || exit 0

ts() { date '+%Y-%m-%d %H:%M:%S'; }

# Job 1: purge stale terminal pending rows.
deleted=$(sqlite3 "$DB" <<SQL 2>/dev/null
PRAGMA busy_timeout=5000;
DELETE FROM pending_messages
  WHERE status IN ('failed','processed')
    AND created_at_epoch < (strftime('%s','now')-${RETENTION_SECONDS})*1000;
SELECT changes();
SQL
)
deleted=${deleted:-0}
if [ "$deleted" -gt 0 ] 2>/dev/null; then
    printf '[%s] purged stale pending rows count=%s\n' "$(ts)" "$deleted" >> "$LOG"
fi

# Job 2: wedge detection via log scan.
[ -f "$PID_FILE" ] || exit 0
today_log="$LOG_DIR/claude-mem-$(date '+%Y-%m-%d').log"
[ -f "$today_log" ] || exit 0

# Portable cutoff timestamp (BSD date on macOS, GNU date on Linux).
cutoff=$(date -v-${WEDGE_WINDOW_MIN}M '+%Y-%m-%d %H:%M:%S' 2>/dev/null \
       || date -d "${WEDGE_WINDOW_MIN} minutes ago" '+%Y-%m-%d %H:%M:%S' 2>/dev/null) \
       || exit 0

recent=$(awk -v c="$cutoff" '
    /agent pool slot/ {
        ts = substr($0, 2, 19)
        if (ts > c) n++
    }
    END { print n+0 }
' "$today_log")
recent=${recent:-0}

[ "$recent" -lt "$WEDGE_COUNT" ] 2>/dev/null && exit 0

pid=$(sed -n 's/.*"pid"[[:space:]]*:[[:space:]]*\([0-9]\{1,\}\).*/\1/p' "$PID_FILE" | head -1)
[ -z "$pid" ] && exit 0

if ps -p "$pid" -o command= 2>/dev/null | grep -q worker-service.cjs; then
    kill "$pid" 2>/dev/null
    printf '[%s] killed wedged worker pid=%s recent_pool_timeouts=%s\n' "$(ts)" "$pid" "$recent" >> "$LOG"
fi

exit 0
