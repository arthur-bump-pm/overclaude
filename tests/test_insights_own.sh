#!/bin/bash
# swap-guard insights: as burn does, each Mac keeps its last read (insights-own.<days>.raw)
# and sends it as is while it is under 10 minutes old; --fresh reads the logs again; the
# tick keeps it fresh only while insights is in use, and never stamps a request itself.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
B="$HOME/.claude-swap-backup"
NOW=$(date +%s)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
L="$HOME/.claude/projects/-w"; mkdir -p "$L"
call() { # call <id> <epoch>
  jq -cn --arg id "$1" --arg ts "$(iso "$2")" \
    '{type:"assistant", timestamp:$ts, sessionId:"s1", cwd:"/tmp",
      message:{id:$id, model:"claude-opus-5-5", content:[], usage:{input_tokens:1000, output_tokens:100}}}'
}
calls() { jq '[.claudeActivity[].tokens] | add // 0 | . / 1100'; }   # 1,100 tokens a call
mtime() { stat -f %m "$1" 2>/dev/null || echo 0; }
age() { touch -t "$(date -r $(( $(date +%s) - $2 )) +%Y%m%d%H%M.%S)" "$1"; }
{ jq -cn '{type:"user", sessionId:"s1", message:{content:"hello"}}'; call m1 $((NOW - 3600)); } > "$L/s1.jsonl"
OWN="$B/cache/insights-own.7.raw"

# 1 · a read leaves this Mac's read (complete) and a request stamp
assert_eq "$("$SG" insights --days 7 | calls)" "1" "first read counts the log"
assert_eq "$(tail -n 1 "$OWN" 2>/dev/null)" "END" "this Mac's read is kept, complete"
[ -f "$B/cache/insights-wanted.7" ] && pass || fail "a request leaves the insights-wanted stamp"

# 2 · within 10 minutes the kept read is sent; --fresh reads again
call m2 $((NOW - 1800)) >> "$L/s1.jsonl"
rm -f "$B/cache/insights.7.json"
assert_eq "$("$SG" insights --days 7 | calls)" "1" "kept read under 10 min is sent as is"
assert_eq "$("$SG" insights --days 7 --fresh | calls)" "2" "--fresh reads the logs again"
call m3 $((NOW - 900)) >> "$L/s1.jsonl"
rm -f "$B/cache/insights.7.json"; age "$OWN" 700
assert_eq "$("$SG" insights --days 7 | calls)" "3" "kept read over 10 min is read again"

# 3 · the tick reads a range in use again (and keeps the logs read for burn too)
tick() { ( . "$SG"; _burn_tick ); }
call m4 $((NOW - 60)) >> "$L/s1.jsonl"
age "$OWN" 400; before=$(mtime "$OWN")
age "$B/cache/insights-wanted.7" 8000; tick
assert_eq "$(mtime "$OWN")" "$before" "tick leaves a range nobody asked for in 2 h"
age "$B/cache/insights-wanted.7" 60; wanted=$(mtime "$B/cache/insights-wanted.7")
mkdir "$B/cache/insights.lock"; tick
assert_eq "$(mtime "$OWN")" "$before" "no read while another holds the lock"
rmdir "$B/cache/insights.lock"; tick
[ "$(mtime "$OWN")" -gt "$before" ] && pass || fail "tick reads a range in use again"
assert_eq "$(mtime "$B/cache/insights-wanted.7")" "$wanted" "the tick never stamps a request itself"
rm -f "$B/cache/insights.7.json"
assert_eq "$("$SG" insights --days 7 | calls)" "4" "the next request gets the tick's read at once"
k=$(printf '%s' "$L/s1.jsonl" | /usr/bin/shasum | cut -c1-20)
assert_eq "$(cat "$B/cache/burn/$k.m")" "$(stat -f '%m %z' "$L/s1.jsonl")" "the insights read leaves burn's facts up to date as well"
[ -d "$B/cache/insights.lock" ] && fail "lock left behind" || pass
rm -rf "$HOME"
finish
