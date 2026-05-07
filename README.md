# claude-mem-fix

Local workaround for [thedotmack/claude-mem #2301](https://github.com/thedotmack/claude-mem/issues/2301): the long-running worker daemon's SDK agent pool can wedge silently for days, and per-session `pending_messages` cleanup never fires because `finalizeSession` is only called from `handleGeneratorExit`.

This repo installs a single SessionStart hook that:

1. **Cleans terminal `pending_messages`** older than 24h (`status IN ('failed','processed')`) so they don't accumulate forever.
2. **Detects a wedged worker** by scanning the last 10 minutes of the claude-mem log for `agent pool slot` timeout errors. If 3+ are found, kills the worker; the next claude-mem hook respawns it with a clean pool.

That's it. Two SQL deletes and a log grep. No daemon, no launchd, no extra dependencies beyond what Claude Code + claude-mem already require.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/KrisWonka/claude-mem-fix/main/install.sh | bash
```

Re-run the same command to upgrade.

Requires `curl`, `python3`, and an existing `~/.claude` directory (i.e. Claude Code installed).

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/KrisWonka/claude-mem-fix/main/uninstall.sh | bash
```

## What it touches

- Writes `~/.claude/hooks/claude-mem-watchdog.sh`
- Adds one entry under `hooks.SessionStart` in `~/.claude/settings.json` (idempotent — won't duplicate)
- Logs actions to `~/.claude-mem/logs/watchdog.log`

It does **not** modify the claude-mem plugin itself, the database schema, or anything outside `~/.claude` and `~/.claude-mem/logs`.

## Tunables

Override via env vars (set before Claude Code launches):

| Var | Default | Meaning |
|---|---|---|
| `CLAUDE_MEM_RETENTION_SECONDS` | `86400` | Age threshold for purging terminal `pending_messages` |
| `CLAUDE_MEM_WEDGE_WINDOW_MIN` | `10` | Look-back window for log scan |
| `CLAUDE_MEM_WEDGE_COUNT` | `3` | Min "agent pool slot" timeouts in window to trigger kill |

## Status

This is a symptom-level workaround. The proper fix lives upstream — see #2301 fixes (1) `SessionEnd` → worker `/complete` HTTP, or (2) in-worker stuck-session sweeper. Until either lands, this script keeps the queue from accumulating and the worker from staying wedged across multi-day sessions.

## License

MIT
