#!/bin/bash
# swap-guard burn: each Mac keeps its last read (burn-own.<days>.raw) and sends it as is
# while it is under 10 minutes old; --fresh reads the logs again; the tick (on mem tick)
# keeps it fresh only while Burn is in use, and never stamps a request itself.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 2
B="$HOME/.claude-swap-backup"
NOW=$(date +%s)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
L="$HOME/.claude/projects/-w"; mkdir -p "$L"
call() { # call <session> <id> <epoch>
  jq -cn --arg s "$1" --arg id "$2" --arg ts "$(iso "$3")" \
    '{type:"assistant", timestamp:$ts, sessionId:$s, cwd:"/tmp", gitBranch:"",
      message:{id:$id, model:"claude-opus-5-5", content:[], usage:{input_tokens:1000, output_tokens:100}}}'
}
{ jq -cn '{type:"user", sessionId:"s1", message:{content:"hello"}}'; call s1 m1 $((NOW - 3600)); call s1 m2 $((NOW - 1800)); } > "$L/s1.jsonl"
calls() { jq -r .calls; }
mtime() { stat -f %m "$1" 2>/dev/null || echo 0; }
age() { touch -t "$(date -r $(( $(date +%s) - $2 )) +%Y%m%d%H%M.%S)" "$1"; }

# 1 · a read leaves this Mac's raw (complete) and a request stamp
assert_eq "$("$SG" burn --days 7 | calls)" "2" "first read counts the log"
OWN="$B/cache/burn-own.7.raw"
assert_eq "$(tail -n 1 "$OWN" 2>/dev/null)" "END" "this Mac's read is kept, complete"
[ -f "$B/cache/burn-wanted.7" ] && pass || fail "a request leaves the burn-wanted stamp"

# 2 · a new call within 10 minutes is answered from the kept read (the hub cache gone)
call s1 m3 $((NOW - 60)) >> "$L/s1.jsonl"
rm -f "$B/cache/burn.7.json"
assert_eq "$("$SG" burn --days 7 | calls)" "2" "kept read under 10 min is sent as is"
assert_eq "$("$SG" burn --days 7 --fresh | calls)" "3" "--fresh reads the logs again"
assert_eq "$(tail -n 1 "$OWN")" "END" "--fresh replaces the kept read"

# 3 · a kept read over 10 minutes old is read again
call s1 m4 $((NOW - 30)) >> "$L/s1.jsonl"
rm -f "$B/cache/burn.7.json"; age "$OWN" 700
assert_eq "$("$SG" burn --days 7 | calls)" "4" "kept read over 10 min is read again"

# 4 · an incomplete kept read (no END) is never sent
rm -f "$B/cache/burn.7.json"; sed -i '' '$d' "$OWN"
assert_eq "$("$SG" burn --days 7 | calls)" "4" "incomplete kept read is read again"
assert_eq "$(tail -n 1 "$OWN")" "END" "and replaced by a complete one"

# 5 · the tick: reads again only a range in use (stamp ≤ 2 h) whose read is ≥ 5 min old
tick() { ( . "$SG"; _burn_tick ); }
call s1 m5 $((NOW - 20)) >> "$L/s1.jsonl"
age "$OWN" 400; before=$(mtime "$OWN")
age "$B/cache/burn-wanted.7" 8000; tick
assert_eq "$(mtime "$OWN")" "$before" "tick leaves a range nobody asked for in 2 h"
age "$B/cache/burn-wanted.7" 60; wanted=$(mtime "$B/cache/burn-wanted.7")
SWAP_NO_BURN_TICK=1 tick
assert_eq "$(mtime "$OWN")" "$before" "SWAP_NO_BURN_TICK turns the tick off"
printf '{"at":1,"level":"critical"}\n' > "$B/cache/mem.json"; tick
assert_eq "$(mtime "$OWN")" "$before" "no read while memory is critical"
rm -f "$B/cache/mem.json"
mkdir "$B/cache/burn.lock"; tick
assert_eq "$(mtime "$OWN")" "$before" "no read while another holds the lock"
rmdir "$B/cache/burn.lock"
tick
[ "$(mtime "$OWN")" -gt "$before" ] && pass || fail "tick reads a range in use again"
assert_eq "$(mtime "$B/cache/burn-wanted.7")" "$wanted" "the tick never stamps a request itself"
rm -f "$B/cache/burn.7.json"
assert_eq "$("$SG" burn --days 7 | calls)" "5" "the next request gets the tick's read at once"
[ -d "$B/cache/burn.lock" ] && fail "lock left behind" || pass
before=$(mtime "$OWN"); tick
assert_eq "$(mtime "$OWN")" "$before" "a read under 5 min is left alone"
# a read stopped by the tick's time limit lets go of the lock (its EXIT trap never runs)
age "$OWN" 400; before=$(mtime "$OWN")
mkdir -p "$HOME/.local/bin"; printf '#!/bin/bash\nsleep 4\n' > "$HOME/.local/bin/find"; chmod +x "$HOME/.local/bin/find"
SWAP_BURN_TICK_LIMIT=1 tick
[ -d "$B/cache/burn.lock" ] && fail "a timed-out tick read leaves burn.lock behind" || pass
assert_eq "$(mtime "$OWN")" "$before" "a timed-out read keeps the last good one"
rm -f "$HOME/.local/bin/find"
# mem tick carries it (the wiring)
age "$OWN" 400; before=$(mtime "$OWN")
"$SG" mem tick >/dev/null 2>&1
[ "$(mtime "$OWN")" -gt "$before" ] && pass || fail "mem tick runs the burn tick"
rm -rf "$HOME"
finish
