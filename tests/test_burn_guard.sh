#!/bin/bash
# swap-guard burn-guard: a session is told once when its context passes the line (and
# again past 1.6x), and when its usage passes $100 (and each doubling).
. "$(dirname "$0")/lib.sh"
new_home
T="$HOME/t.jsonl"; : > "$T"
# msg <id> <cache read> [output]: one Opus 5.5 call with that much context
msg() { jq -cn --arg id "$1" --argjson r "$2" --argjson o "${3:-100}" \
  '{type:"assistant", sessionId:"s", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:$r, cache_creation_input_tokens:0}}}'; }
hook() { jq -cn --arg t "$T" --arg a "${1:-}" '{session_id:"s", transcript_path:$t, tool_name:"Bash"} + (if $a != "" then {agent_id:$a} else {} end)' \
  | "$SG" burn-guard --hook | jq -r '.hookSpecificOutput.additionalContext // empty'; }

msg m1 100000 >> "$T"
assert_eq "$(hook)" "" "a small session hears nothing"
msg m2 260000 >> "$T"; msg m2 260000 >> "$T"   # streamed twice: one call
assert_contains "$(hook)" "context is now 261k" "past 250k: told once"
msg m3 270000 >> "$T"
assert_eq "$(hook)" "" "still past the line: not told again"
msg m4 420000 >> "$T"
assert_contains "$(hook)" "several times what it did" "past 1.6x the line: told again, more firmly"
msg m5 30000 >> "$T"
assert_eq "$(hook)" "" "after a compaction the context is small again"
msg m6 300000 >> "$T"
assert_contains "$(hook)" "context is now 301k" "and can be told again when it grows back"
assert_eq "$(hook sub1)" "" "a subagent is never told"
assert_eq "$(hook)" "" "nothing new in the log: silent"
# Usage: 5M output at $20/M = $100 crosses the line, then $200. (A new prompt first: one
# notice per turn, and this turn already had a context note.)
turn() { printf '{"session_id":"s","prompt":"go on"}' | "$SG" budget --hook >/dev/null; }
turn
msg u1 1000 5000000 >> "$T"
assert_contains "$(hook)" "has used about \$10" "past \$100 of usage: told with the amount"
msg u2 1000 5000000 >> "$T"
assert_contains "$(hook)" "has used about \$20" "at \$200 (the next doubling): told again"
msg u3 1000 100 >> "$T"
assert_eq "$(hook)" "" "between doublings: silent"
"$SG" burn-guard off >/dev/null
msg u4 1000 20000000 >> "$T"
assert_eq "$(hook)" "" "off: silent"
assert_eq "$("$SG" burn-guard status | jq -r .burnGuard)" "false" "status says off"
"$SG" burn-guard on >/dev/null
assert_eq "$("$SG" burn-guard status | jq -r .burnGuard)" "true" "on again"
# A log first seen already huge is counted from the end, and the message says so.
B="$HOME/big.jsonl"; msg b1 1000 6000000 > "$B"; head -c 3000 /dev/zero | tr '\0' ' ' >> "$B"; printf '\n' >> "$B"; msg b2 1000 100 >> "$B"
big() { jq -cn --arg t "$B" '{session_id:"b", transcript_path:$t}' | SWAP_BG_MAXREAD=1000 "$SG" burn-guard --hook | jq -r '.hookSpecificOutput.additionalContext // empty'; }
assert_eq "$(SWAP_SESSION_USD=1 big)" "" "a huge log: what came before the guard is not counted (no \$120 warning)"
msg b3 1000 100000 >> "$B"
assert_contains "$(SWAP_SESSION_USD=1 big)" "since the guard started watching" "later usage is, and the message says it is partial"
finish
