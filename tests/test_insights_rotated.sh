#!/bin/bash
# swap-guard insights reads every rotation of cswap's switch log, oldest first: the
# newest file alone starts days into the period and would charge everything before
# its first switch to one account.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 2
ST="$HOME/.claude-swap-backup"; NOW=$(date +%s); D=86400
loc() { date -r "$1" '+%Y-%m-%d %H:%M:%S'; }
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
{ echo "$(loc $((NOW - 6 * D))),100 - INFO - Switched from account 2 to 1"
  echo "$(loc $((NOW - 5 * D))),100 - INFO - Switched from account 1 to 2"; } > "$ST/claude-swap.log.1"
echo "$(loc $((NOW - 2 * D))),100 - INFO - Switched from account 2 to 1" > "$ST/claude-swap.log"
T="$HOME/.claude/projects/-w"; mkdir -p "$T"
msg() { # msg <session> <id> <epoch> <model> <in> <out>
  jq -cn --arg s "$1" --arg id "$2" --arg ts "$(iso "$3")" --arg m "$4" --argjson i "$5" --argjson o "$6" --arg cwd "$HOME/myproject" \
    '{type:"assistant", timestamp:$ts, sessionId:$s, cwd:$cwd, message:{id:$id, model:$m, usage:{input_tokens:$i, output_tokens:$o}}}'
}
{ msg r1 A $((NOW - 11 * D / 2)) claude-opus-5-5 1000000 0     # between the rotated switches: work ($4)
  msg r1 B $((NOW - 3 * D)) claude-sonnet-5-5 1000000 0        # after them: personal ($2)
} > "$T/r1.jsonl"
o="$("$SG" insights --days 7 --fresh)"
assert_eq "$(printf '%s' "$o" | jq -r '.accounts[] | select(.alias == "work") | .usd | round')" "4" "a switch in a rotated log counts (work)"
assert_eq "$(printf '%s' "$o" | jq -r '.accounts[] | select(.alias == "personal") | .usd | round')" "2" "later work stays on the account switched to"
finish
