#!/bin/bash
# Regressions for audit counterexamples still open on 7 Dec 2026:
#   A4  a rate-limit switch never picks the active slot, also when cswap writes the
#       active slot number as a string and the account numbers as numbers;
#   C12 after a session log is rewritten (shorter than what was read), burn guard
#       starts the usage count AND its warning levels again.
. "$(dirname "$0")/lib.sh"
new_home
B="$HOME/.claude-swap-backup"; mkdir -p "$B/ctx"
pick() { bash -c '. "$1"; _rl_pick "$2" "" "$(date +%s)"' _ "$SG" "$1" | jq -r '.number // empty'; }
acct() { printf '{"number":%s,"email":"a%s@example.com","usageStatus":"ok","usage":{"sevenDay":{"pct":%s},"fiveHour":{"pct":0}}}' "$1" "$1" "$2"; }
L1="{\"activeAccountNumber\":1,\"accounts\":[$(acct 1 5),$(acct 2 50)]}"
L2="{\"activeAccountNumber\":\"1\",\"accounts\":[$(acct 1 5),$(acct 2 50)]}"
assert_eq "$(pick "$L1")" "2" "control: the active slot (a number) is never the target"
assert_eq "$(pick "$L2")" "2" "A4: nor when its number is written as a string"

T="$HOME/t.jsonl"
msg() { jq -cn --arg id "$1" --argjson o "$2" '{type:"assistant", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:1000, cache_creation_input_tokens:0}}}'; }
hook() { jq -cn --arg t "$T" '{session_id:"s", transcript_path:$t, tool_name:"Bash"}' | "$SG" burn-guard --hook | jq -r '.hookSpecificOutput.additionalContext // empty'; }
# Already warned at $100 and $200 for a log 10 MB long; the log is now rewritten (short)
# and its new usage passes $100: that is told again.
printf '10000000 250 0 2 - \n' > "$B/ctx/s.burn"
msg m1 6000000 > "$T"
assert_contains "$(hook)" "has used about \$1" "C12: a rewritten log's usage is warned about from the first line again"
rm -rf "$HOME"
finish
