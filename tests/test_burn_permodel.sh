#!/bin/bash
# swap-guard burn: what 1% of a week is per model, and week by week. Usage on one
# account over 72 hours in each of two weeks (Opus and Fable in changing mixes) and week
# readings made from known rates ($20 of Opus or $8 of Fable per 1% of the week, $5 of
# Fable per 1% of the Fable limit): the fit must find those rates again, a model barely
# used is not measured, and a rate that changes in week 2 is found and said.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
NOW=$(date +%s)
ST="$HOME/.claude-swap-backup"
L="$HOME/.claude/projects/-w"; mkdir -p "$L"
D=86400
# Two whole UTC weeks, both ended: the Monday two weeks before this week's.
DAY=$((NOW / D)); BASE=$(( (DAY - (DAY + 3) % 7 - 14) * D ))
# logs <opus output tokens> <fable output tokens>: in each week, 24 windows of 3 hours,
# each with its own number of Opus and Fable calls (so the two can be told apart),
# and a Sonnet call in a few of them.
logs() {
  jq -cn --argjson base "$BASE" --argjson oo "$1" --argjson fo "$2" --argjson light "${LIGHT:-0}" --arg cwd "$HOME/myproject" '
    [2,8,4,6,0,9,3,7] as $op
    | def nf($wk; $j): if $wk == 1 and $light == 1 then (if $j % 6 == 0 then 6 else 0 end) else [10,2,14,6,9,0,12,13][$j % 8] end;
    def call($id; $t; $m; $out): {type:"assistant", timestamp:($t | todate), sessionId:"s1", cwd:$cwd,
        message:{id:$id, model:$m, usage:{input_tokens:1000, output_tokens:$out}}};
    range(0; 2) as $wk | range(0; 24) as $j | ($base + $wk * 604800 + $j * 10800) as $w0
    | (range(0; $op[$j % 8]) as $k | call("o\($wk)-\($j)-\($k)"; $w0 + ($k % 3) * 3600 + 600 + $k * 10; "claude-opus-5-5"; $oo)),
      (range(0; nf($wk; $j)) as $k | call("f\($wk)-\($j)-\($k)"; $w0 + ($k % 3) * 3600 + 900 + $k * 10; "claude-fable-5-1"; $fo)),
      (if $j % 6 == 0 then call("s\($wk)-\($j)"; $w0 + 1200; "claude-sonnet-5-5"; 1000) else empty end)' > "$L/s1.jsonl"
}
j() { printf '%s' "$o" | jq -r "$1"; }
# The price of a call, from burn itself (prices change; the test must not).
logs 1000000 1000000
o="$("$SG" burn --days 21 --fresh)"
po=$(j '.byModel[] | select(.name == "opus") | .usd / .calls')
pf=$(j '.byModel[] | select(.name == "fable") | .usd / .calls')
# Calls of about $5 (Opus) and $2 (Fable): about $590 and $400 a week.
oo=$(awk -v p="$po" 'BEGIN { printf "%d", 5 / p * 1000000 }')
fo=$(awk -v p="$pf" 'BEGIN { printf "%d", 2 / p * 1000000 }')
logs "$oo" "$fo"
o="$("$SG" burn --days 21 --fresh)"
co=$(j '.byModel[] | select(.name == "opus") | .usd / .calls')
cf=$(j '.byModel[] | select(.name == "fable") | .usd / .calls')
# readings <Opus $ per 1% in week 1> <in week 2>: a reading at the start of every window;
# the week rises by Opus over that rate plus Fable over $8, the Fable limit by Fable
# over $5 (to one decimal, as the real readings round). Each week its own reset.
readings() {
  jq -cn --argjson base "$BASE" --argjson co "$co" --argjson cf "$cf" --argjson r1 "$1" --argjson r2 "$2" --argjson light "${LIGHT:-0}" '
    [2,8,4,6,0,9,3,7] as $op
    | def nf($wk; $j): if $wk == 1 and $light == 1 then (if $j % 6 == 0 then 6 else 0 end) else [10,2,14,6,9,0,12,13][$j % 8] end;
    range(0; 2) as $wk | (if $wk == 0 then $r1 else $r2 end) as $ro
    | foreach range(0; 25) as $i ({w: 5, f: 5};
        if $i == 0 then . else {w: (.w + $op[($i - 1) % 8] * $co / $ro + nf($wk; $i - 1) * $cf / 8), f: (.f + nf($wk; $i - 1) * $cf / 5)} end;
        {ts: (($base + $wk * 604800 + $i * 10800) | todate), mac: "x", acct: "work", active: true,
         w: (.w * 10 | round / 10), fable: (.f * 10 | round / 10), resetsAt: "203\($wk)-01-01T00:00:00.000Z"})' > "$ST/usage-history.jsonl"
}
readings 20 20
o="$("$SG" burn --days 21 --fresh)"
m() { printf '%s' "$o" | jq -r --arg m "$1" ".week.byModel[] | select(.model == \$m) | $2"; }
near() { awk -v a="$1" -v b="$2" 'BEGIN { d = a / b - 1; if (d < 0) d = -d; if (d <= 0.1) print "yes"; else print "no (" a ")" }'; }
assert_eq "$(j '.week.windows')" "48" "24 windows of 3 hours a week between the readings"
assert_eq "$(m opus .measured)" "true" "Opus is measured"
assert_eq "$(near "$(m opus .usdPerPct)" 20)" "yes" "1% of a week is about \$20 of Opus"
assert_eq "$(m fable .measured)" "true" "Fable is measured"
assert_eq "$(near "$(m fable .usdPerPct)" 8)" "yes" "1% of a week is about \$8 of Fable"
assert_eq "$(near "$(m opus .tokensPerPct)" "$(j '.byModel[] | select(.name == "opus") | (.tokens / .usd * 20)')")" "yes" "Opus tokens per 1%: the rate times its tokens per dollar"
assert_eq "$(m opus '.outPerPct > 0 and .lo <= .usdPerPct and .usdPerPct <= .hi')" "true" "output tokens per 1% and a range around the figure"
assert_eq "$(m sonnet '[.measured, .reason] | join(",")')" "false,not enough use yet" "a model barely used is not measured"
assert_eq "$(j '.week.fableLimit.measured')" "true" "the Fable limit is measured"
assert_eq "$(near "$(j '.week.fableLimit.usdPerPct')" 5)" "yes" "1% of the Fable limit is about \$5 of Fable"
assert_eq "$(j '.week.fitR2 > 0.95 and .week.pooledR2 < .week.fitR2')" "true" "the per-model fit explains the readings better than one pooled rate"
assert_eq "$(j '[.week.series[] | .windows] | join(",")')" "24,24" "week by week: two weeks of 24 windows"
assert_eq "$(j '[.week.series[] | .opus.measured, .fable.measured] | join(",")')" "true,true,true,true" "each week measured on its own"
assert_eq "$(j '.week.series[0].weekStart')" "$(date -u -r "$BASE" +%F)" "a week starts on its Monday"
assert_eq "$(j '[.week.series[] | .pooled.usdPerPct > 0, .opus.tokensPerPct > 0, .opus.outPerPct > 0] | all')" "true" "each week: a pooled rate, tokens and output tokens per 1%"
assert_eq "$(j '.week.verdict.state')" "same" "a steady rate: the same as before"
assert_eq "$(j '.week.verdict.text')" "Same as before (2 weeks of readings)" "said plainly"
assert_eq "$(j '.week.history | length')" "1" "this read is kept for tracking"
assert_eq "$(wc -l < "$ST/calibration.jsonl" | tr -d ' ')" "1" "one record in calibration.jsonl"
assert_eq "$(jq length "$ST/week-series.json")" "2" "the weeks are kept in week-series.json"
t="$("$SG" burn --days 21 --text)"
assert_contains "$t" "1% of a week ≈ \$20 of Opus (≈ " "text: what 1% of a week is in Opus, with tokens"
assert_contains "$t" "of Fable (≈ " "text: and in Fable"
assert_contains "$t" "Sonnet: not enough use yet" "text: the model barely used"
assert_contains "$t" "1% of the Fable limit ≈ \$5 of Fable" "text: the Fable limit"
assert_contains "$t" "Week by week: Same as before" "text: the verdict"
# The limit changes: in week 2, 1% of the week is only $15 of Opus.
readings 20 15
o="$("$SG" burn --days 21 --fresh)"
assert_eq "$(near "$(j '.week.series[0].opus.usdPerPct')" 20)" "yes" "week 1: \$20 of Opus per 1%"
assert_eq "$(near "$(j '.week.series[1].opus.usdPerPct')" 15)" "yes" "week 2: \$15 of Opus per 1%"
assert_eq "$(near "$(j '.week.series[1].fable.usdPerPct')" 8)" "yes" "week 2: Fable unchanged"
assert_eq "$(j '.week.verdict.state')" "changed" "the change is found"
assert_contains "$(j '.week.verdict.text')" "% less Opus than in the week of $(date -u -r "$BASE" '+%e %b' | sed 's/^ //')" "and said in plain words"
assert_eq "$(near "$(j '.week.verdict.byModel[] | select(.model == "opus") | .change')" -0.25)" "yes" "about 25% less (\$15 against \$20)"
assert_eq "$(wc -l < "$ST/calibration.jsonl" | tr -d ' ')" "1" "a second read the same day replaces that day's record"
assert_eq "$(j '.week.history[0].byModel[] | select(.model == "opus") | .measured')" "true" "the record has the per-model figures"
# A shorter read keeps the weeks it no longer reaches.
o="$("$SG" burn --days 1 --fresh)"
assert_eq "$(j '.week.series | length')" "2" "the kept weeks still show in a 1-day read"
assert_eq "$(j '.week.verdict.state')" "changed" "with their verdict"
# Week 2 with too little Fable to fit on its own, Opus unchanged: the Fable part of
# each rise is taken out at the whole read's rate, so Opus does not look cheaper.
LIGHT=1 logs "$oo" "$fo"; LIGHT=1 readings 20 20
o="$("$SG" burn --days 21 --fresh)"
assert_eq "$(j '.week.series[1].fable.measured')" "false" "week 2: Fable too light to fit"
assert_eq "$(near "$(j '.week.series[1].opus.usdPerPct')" 20)" "yes" "week 2: Opus still \$20 per 1%"
assert_eq "$(j '.week.verdict.state')" "same" "a light Fable week is not a change"
logs "$oo" "$fo"
# An early reset inside a window (a Fable reset takes 12 points off, a coupon all of it)
# sets the whole window's dollars against a small rise, which made 1% look dearer: the fit
# starts over after the fall. Twelve weeks at $20 per 1%, $100 an hour, a reading an hour.
raw="$HOME/fit.raw"
awk 'BEGIN { for (wk = 0; wk < 12; wk++) { t0 = 1790000000 - 1790000000 % 3600 + wk * 604800; w = 0
    for (h = 0; h <= 17; h++) { t = t0 + h * 3600
      if (h > 0) { w += 5; if (h == 7) w -= 12; if (h == 13 && wk % 2) w = 4 }
      printf "x\tH\t%d\twork\ttrue\t%s\tweek-%02d-----\t0\n", t, w, wk
      printf "x\tY\t%d\topus\twork\t100\t1000\t100\n", t } } }' > "$raw"
f="$(python3 -I -c "$( . "$SG"; _burn_fit_py )" "$raw" 3 "" 0)"
assert_eq "$(near "$(printf '%s' "$f" | jq -r '.byModel[] | select(.model == "opus") | .usdPerPct')" 20)" "yes" "early resets in the readings: 1% of a week is still \$20 of Opus"
assert_eq "$(near "$(printf '%s' "$f" | jq -r .pooled.usdPerPct)" 20)" "yes" "and so is the pooled rate"
# Without a working python3 the read still works, with the pooled figure only.
mkdir -p "$HOME/nopy"; printf '#!/bin/sh\nexit 1\n' > "$HOME/nopy/python3"; chmod +x "$HOME/nopy/python3"
readings 20 20
o="$(PATH="$HOME/nopy:$PATH" "$SG" burn --days 21 --fresh)"
assert_eq "$(j '[.week.usdPerPct > 0, (.week | has("byModel"))] | join(",")')" "true,false" "without python3: no per-model figures, the rest as before"
finish
