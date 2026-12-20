#!/bin/bash
# swap-guard burn: tokens and API value by type (input, cache read, cache write, output)
# per model family, what cache reads saved against the input price, what cache writes
# cost over it, fast mode's value and premium, and tokens with no price. Known calls of
# Opus 5.5 (input $4, output $20, 5-minute write $5, 1-hour write $8, read $0.20 per
# million; fast mode doubles them) and one model with no price.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
NOW=$(date +%s)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
L="$HOME/.claude/projects/-w"; mkdir -p "$L"
T0=$((NOW - 86400))
# call <id> <epoch> <model> <input> <write 5m> <write 1h> <read> <output> [speed]
call() {
  jq -cn --arg id "$1" --arg ts "$(iso "$2")" --arg m "$3" --argjson i "$4" --argjson w5 "$5" --argjson w1 "$6" \
    --argjson r "$7" --argjson o "$8" --arg sp "${9:-standard}" --arg cwd "$HOME/myproject" \
    '{type:"assistant", timestamp:$ts, sessionId:"s1", cwd:$cwd,
      message:{id:$id, model:$m, content:[],
               usage:{input_tokens:$i, output_tokens:$o, cache_read_input_tokens:$r, cache_creation_input_tokens:($w5 + $w1),
                      cache_creation:{ephemeral_5m_input_tokens:$w5, ephemeral_1h_input_tokens:$w1}, speed:$sp}}}'
}
{ call m1 "$T0"          claude-opus-5-5 1000000 1000000 0 0 100000      # $4 in + $5 write + $2 out
  call m2 $((T0 + 60))   claude-opus-5-5 0 0 0 2000000 0                 # $0.40 read; saved 2M x ($4 - $0.20)
  call m3 $((T0 + 120))  claude-opus-5-5 1000000 0 0 0 0 fast            # $8 fast; $4 at standard
  call m4 $((T0 + 180))  claude-opus-5-5 0 0 1000000 0 0                 # $8 1-hour write
  call m5 $((T0 + 240))  claude-mystery-1 500 0 0 0 500                  # no price
} > "$L/s1.jsonl"
o="$("$SG" burn --days 7 --fresh)"
j() { printf '%s' "$o" | jq -r "$1"; }
op='.byType.byModel[] | select(.model == "opus")'
assert_eq "$(j "$op | .calls")" "4" "Opus calls counted once each"
assert_eq "$(j "$op | .tokens | [.input, .cacheRead, .cacheWrite, .output] | map(tostring) | join(\",\")")" "2000000,2000000,2000000,100000" "Opus tokens by type"
assert_eq "$(j "$op | .usd | [.input, .cacheRead, .cacheWrite, .output] | map(. * 100 | round | tostring) | join(\",\")")" "1200,40,1300,200" "Opus API value by type (fast input at the fast price)"
assert_eq "$(j "$op | .cacheSavedUsd * 100 | round")" "760" "cache reads saved 2M x (\$4 - \$0.20)"
assert_eq "$(j "$op | .cacheWriteExtraUsd * 100 | round")" "500" "cache writes cost \$1 (5-minute) + \$4 (1-hour) over the input price"
assert_eq "$(j "$op | [.fastUsd, .fastPremiumUsd] | map(. * 100 | round | tostring) | join(\",\")")" "800,400" "fast mode: its value and the premium over standard speed"
assert_eq "$(j '.byType.byModel[] | select(.model == "other") | .unpricedTokens')" "1000" "a model with no price: its tokens are counted as unpriced"
# The split agrees with the totals the rest of the report uses.
assert_eq "$(j '([.byType.byModel[].usd | .input + .cacheRead + .cacheWrite + .output] | add) * 100 | round')" "$(j '.totalUsd * 100 | round')" "value by type sums to the total"
assert_eq "$(j '[.byType.byModel[].tokens | .input + .cacheRead + .cacheWrite + .output] | add')" "$(j '[.byModel[].tokens] | add')" "tokens by type sum to the tokens by model"
assert_eq "$(j '.totalUsd * 100 | round') $(j '[.byModel[].tokens] | add')" "2740 6101000" "the totals the split is checked against"
assert_eq "$(j '.byType.macs | length')" "1" "the Macs that sent the split are named"
finish
