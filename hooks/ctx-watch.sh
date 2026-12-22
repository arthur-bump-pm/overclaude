#!/usr/bin/env bash
# ctx-watch.sh — Claude Code UserPromptSubmit hook. Off by default since 1.20.1 (sessions
# auto-compact and go on); `swap-guard handoff-offer on` turns it on for this Mac.
# Reads the statusline relay for this session and, when context usage
# crosses the threshold (85% of the auto-compact window), injects the
# handoff-offer note into the turn.
# Contract: always exit 0, silent on every error path, defensive jq
# parsing, no state writes on the /handoff | /swap skip path.
exec 2>/dev/null

# Thresholds (contract: variables at top). One offer, near the auto-compact window
# (owner, 2026-12-21: "fix overclaude constantly telling sessions to handoff"; it was
# 60/75/85). Older state files may still hold 60 or 75: those read as below 85.
THRESHOLDS="85"

STATE_ROOT="$HOME/.claude-swap-backup"
CTX_DIR="$STATE_ROOT/ctx"

INPUT="$(cat)" || INPUT=""
[ -f "$STATE_ROOT/handoff-offer.on" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# Skip path FIRST — before any state read/write.
prompt="$(jq -r '.prompt // empty' <<<"$INPUT" 2>/dev/null)"
case "$prompt" in
    "/handoff"*|"/swap"*) exit 0 ;;
esac

session_id="$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null)"
[ -n "$session_id" ] || exit 0

# Relay pct (missing file / null / non-number -> silent exit).
relay="$CTX_DIR/$session_id.json"
[ -f "$relay" ] || exit 0
pct_raw="$(jq -r 'if (.pct|type) == "number" then .pct else empty end' "$relay" 2>/dev/null)"
[ -n "$pct_raw" ] || exit 0
pct="$(awk -v p="$pct_raw" 'BEGIN { printf "%d", p }')"
case "$pct" in ''|*[!0-9]*) exit 0 ;; esac

# State (missing/corrupt -> fired=0 bannered=0).
state="$CTX_DIR/$session_id.state"
fired=0
bannered=0
if [ -f "$state" ]; then
    f="$(jq -r '.fired // 0' "$state" 2>/dev/null)"
    b="$(jq -r '.bannered // 0' "$state" 2>/dev/null)"
    case "$f" in 0|60|75|85) fired=$f ;; esac
    case "$b" in 0|60|75|85) bannered=$b ;; esac
fi

changed=0

# Re-arm rule: if pct < fired-10 -> fired = highest threshold <= pct
# (else 0), and bannered = min(bannered, fired).
if [ "$pct" -lt $(( fired - 10 )) ]; then
    new_fired=0
    for t in $THRESHOLDS; do
        [ "$pct" -ge "$t" ] && new_fired=$t
    done
    fired=$new_fired
    [ "$bannered" -gt "$fired" ] && bannered=$fired
    changed=1
fi

# Fire: highest threshold T with pct >= T and T > fired.
T=0
for t in $THRESHOLDS; do
    [ "$pct" -ge "$t" ] && T=$t
done
# One notice per turn (swap-guard's _notice_drop, inlined: no extra process): if a
# more urgent notice (limit, memory) was just injected, this one waits — `fired` stays
# put, so it comes on the next prompt. Only records from the last few seconds count:
# this hook runs beside the budget hook, which starts the turn's record file, and
# usually finishes first, so older lines are the previous turn's.
notice="$CTX_DIR/$session_id.notice"
held=0
if [ "$T" -gt "$fired" ] && [ -f "$notice" ]; then
    now="$(date +%s)"
    while read -r t w x; do
        case "$t" in ''|*[!0-9]*) continue ;; esac
        if [ "$w" = turn ]; then held=0; continue; fi
        [ "${x:--}" = "-" ] && [ $(( now - t )) -le 5 ] || continue
        case "$w" in limit|memory) held=1 ;; esac
    done < "$notice"
fi
if [ "$T" -gt "$fired" ] && [ "$held" -eq 0 ]; then
    printf '%s\n' "overclaude (context): Context is at ${pct}% of the auto-compact window. After fully completing the user's current request, tell them and OFFER /handoff to continue in a fresh session. Start it only if they accept in their own message; an offer you made is not acceptance. If they decline, drop it."
    { mkdir -p "$CTX_DIR" && printf '%s context -\n' "$(date +%s)" >> "$notice"; } 2>/dev/null
    fired=$T
    changed=1
fi

# Persist only when something changed (atomic write).
if [ "$changed" -eq 1 ]; then
    mkdir -p "$CTX_DIR" || exit 0
    tmp="$state.tmp.$$"
    printf '{"fired":%d,"bannered":%d}\n' "$fired" "$bannered" > "$tmp" && mv -f "$tmp" "$state"
fi
exit 0
