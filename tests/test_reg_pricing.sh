#!/bin/bash
# Invariant G1: one call costs the same dollars on every path. spend, burn and the
# burn-guard hook price the same log (fast-mode calls, 1-hour cache writes, several
# models) to the same total. Before the fix burn and burn-guard priced every call at
# standard speed and burn-guard every cache write at the 5-minute rate.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
L="$HOME/.claude/projects/-w"; mkdir -p "$L"; T="$L/s.jsonl"
NOW=$(date +%s)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
# call <id> <model> <speed> <in> <cw5> <cw1h> <read> <out>
call() {
  jq -cn --arg id "$1" --arg m "$2" --arg sp "$3" --argjson i "$4" --argjson w5 "$5" --argjson w1 "$6" --argjson r "$7" --argjson o "$8" \
    --arg ts "$(iso $((NOW - 600)))" \
    '{type:"assistant", timestamp:$ts, sessionId:"s", cwd:"/tmp", message:{id:$id, model:$m, content:[],
      usage:({input_tokens:$i, output_tokens:$o, cache_read_input_tokens:$r, cache_creation_input_tokens:($w5 + $w1),
              cache_creation:{ephemeral_5m_input_tokens:$w5, ephemeral_1h_input_tokens:$w1}}
             + (if $sp == "" then {} else {speed:$sp} end))}}'
}
{ jq -cn '{type:"user", sessionId:"s", message:{content:"go"}}'
  call a claude-opus-5-5 ""       1000 2000 0     50000 100
  call b claude-opus-5-5 fast     1000 0    3000  60000 200
  call c claude-fable-5-2 fast    500  1000 1000  20000 300
  call d claude-fable-5-2 standard 500 0    0     10000 50
  call e claude-sonnet-5-5 ""     800  0    4000  0     70
} > "$T"
spend="$("$SG" spend --days 7 | jq -r '.usd')"
burn="$("$SG" burn --days 7 --fresh | jq -r '.totalUsd')"
jq -cn --arg t "$T" '{session_id:"s", transcript_path:$t, tool_name:"Bash"}' | "$SG" burn-guard --hook >/dev/null
guard="$(awk '{print $2}' "$HOME/.claude-swap-backup/ctx/s.burn" 2>/dev/null)"
r() { awk -v x="$1" 'BEGIN { printf "%.4f", x }'; }
assert_eq "$(r "$burn")" "$(r "$spend")" "burn total = spend total (fast calls, 1-hour writes)"
assert_eq "$(r "$guard")" "$(r "$spend")" "burn-guard total = spend total"
# The hand-computed figure, so all three can't agree on a wrong number.
want=$(awk 'BEGIN {
  a = (1000*4 + 100*20 + 2000*5 + 50000*0.20) / 1e6
  b = (1000*8 + 200*40 + 3000*16 + 60000*0.40) / 1e6
  c = (500*16 + 300*80 + 1000*20 + 1000*32 + 20000*0.40) / 1e6
  d = (500*8 + 50*40 + 10000*0.20) / 1e6
  e = (800*2 + 70*10 + 4000*4) / 1e6
  printf "%.4f", a + b + c + d + e }')
assert_eq "$(r "$spend")" "$want" "spend matches the price table by hand"
assert_eq "$("$SG" burn --days 7 | jq -r '[.byModel[].name] | sort | join(",")')" "fable,opus,sonnet" "fast calls still group under their model family"
rm -rf "$HOME"
finish
