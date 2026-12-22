#!/bin/bash
# The hooks that run on every tool call and prompt stay cheap: what they use stands at
# the top of swap-guard and nothing after it is read, a quiet call starts no jq, and
# what they keep between calls is worked out again as soon as the usage changes.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
B="$HOME/.claude-swap-backup"; NOW="$(date +%s)"; FUT="$(iso_in 86400)"
export SWAP_GUARD_NO_LAUNCHCTL=1

# 1 · every function and setting a hook can reach is above the "hook calls end here" line
MARK="$(/usr/bin/grep -n '^# ==== hook calls end here' "$SG" | cut -d: -f1)"
assert_eq "$(printf '%s\n' "$MARK" | /usr/bin/grep -c '^[0-9]*$')" "1" "one end line for the hooks"
late="$(bash -c '. "$1"; shopt -s extdebug
  for f in $(declare -F | awk "{ print \$3 }"); do
    set -- "$1" "$2" $(declare -F "$f"); echo "@@ $f $4"; declare -f "$f" | tail -n +2
  done' _ "$SG" x | awk -v mark="$MARK" -v sg="$SG" '
  BEGIN { while ((getline l < sg) > 0) { n++; if (match(l, /^[A-Z_][A-Z0-9_]*=/)) { v = substr(l, 1, RLENGTH - 1); if (!(v in gl)) gl[v] = n } } }
  /^@@ / { f = $2; line[f] = $3; next }
  { body[f] = body[f] "\n" $0 }
  END {
    q[++nq] = "cmd_checkpoint"; q[++nq] = "cmd_burn_guard"; q[++nq] = "cmd_budget"; q[++nq] = "cmd_loop_guard"; q[++nq] = "_mem_gate"
    for (i = 1; i <= nq; i++) {
      f = q[i]; if (f in seen) continue; seen[f] = 1; reached++
      if (line[f] > mark) print "function " f
      s = body[f]; gsub(/[^A-Za-z0-9_]+/, " ", s); k = split(s, w, " ")
      for (j = 1; j <= k; j++) { if (w[j] in line && !(w[j] in seen)) q[++nq] = w[j]; if (w[j] in gl && gl[w[j]] > mark && !(w[j] in told)) { told[w[j]] = 1; print "setting " w[j] } }
    }
    print "reached " (reached > 30 ? "enough" : reached)
  }' | /usr/bin/grep -v '^setting P$')"
assert_eq "$late" "reached enough" "nothing a hook uses stands below the end line"

# 2 · and nothing below it is read: the hooks work with the rest of the file broken
CUT="$HOME/swap-guard-cut"
{ awk -v m="$MARK" 'NR <= m { print; next } { print } /^fi$/ { exit }' "$SG"; echo 'echo READ-ON; exit 97'; echo 'if ((( then'; } > "$CUT"; chmod +x "$CUT"
usage() { # usage <pct of 1> <pct of 2> [age] — the two accounts' weeks
  jq -n --arg r "$FUT" --argjson t "$(( $(date +%s) - ${3:-0} ))" --argjson a "$1" --argjson b "$2" \
    '{accounts: {"1": {fetchedAt: $t, lastGood: {seven_day: {pct: $a, resets_at: $r}}}, "2": {fetchedAt: $t, lastGood: {seven_day: {pct: $b, resets_at: $r}}}}}' > "$B/cache/usage.new"
  mv "$B/cache/usage.new" "$B/cache/usage.json"
}
usage 40 30
LOG="$HOME/s1.jsonl"
call() { printf '{"type":"assistant","message":{"id":"%s","model":"claude-opus-5-5","usage":{"input_tokens":1000000,"output_tokens":1000000}}}\n' "$1"; }
call m1 > "$LOG"
input() { printf '{"session_id":"%s","transcript_path":"%s","tool_name":"Bash","tool_input":{"command":"ls"},"prompt":"hi"}' "$1" "$LOG"; }
for h in "checkpoint --hook" "burn-guard --hook" "budget --hook" "loop-guard --hook" "mem --gate"; do
  # shellcheck disable=SC2086
  out="$(input cut | "$CUT" $h 2>&1)"; rc=$?
  assert_eq "$rc:$out" "0:" "$h ends before the rest of the file"
done
assert_eq "$(cut -d' ' -f2 "$B/ctx/cut.burn")" "24.0000" "the burn guard counted the call"
assert_contains "$("$SG" checkpoint status)" '"checkpoint":true' "the other forms of a hook command still work"
assert_contains "$("$SG" mem gate status 2>&1)" "true" "and mem's"

# 3 · a quiet call starts few programs: jq is counted through a stand-in
mkdir -p "$HOME/count"; REAL_JQ="$(command -v jq)"
printf '#!/bin/bash\necho x >> "%s/jq.n"\nexec "%s" "$@"\n' "$HOME" "$REAL_JQ" > "$HOME/count/jq"; chmod +x "$HOME/count/jq"
njq() { # njq <hook...> — jq starts in one call
  : > "$HOME/jq.n"; input quiet | PATH="$HOME/count:$PATH" "$SG" "$@" > /dev/null 2>&1; wc -l < "$HOME/jq.n" | tr -d ' '
}
njq checkpoint --hook > /dev/null; njq budget --hook > /dev/null; njq burn-guard --hook > /dev/null
assert_eq "$(njq checkpoint --hook)" "0" "checkpoint: no jq while nothing changed"
assert_le "$(njq budget --hook)" 3 "budget: at most three"
call m2 >> "$LOG"
assert_le "$(njq burn-guard --hook)" 2 "burn guard: at most two"

# 4 · what is kept between calls follows the usage at once
ckpt() { input "$1" | "$SG" checkpoint --hook; }
assert_eq "$(ckpt s4)" "" "40%: quiet"
usage 98 30
assert_contains "$(ckpt s4)" "97% weekly usage" "98% on the next call: the route note"
usage 40 30
assert_eq "$(ckpt s5)" "" "back at 40%: quiet again"
jq '.activeAccountNumber = 2' "$B/sequence.json" > "$B/seq.new" && mv "$B/seq.new" "$B/sequence.json"
usage 30 98
assert_contains "$(ckpt s6)" "work has room" "the active account changed: read again"
write_seq 1; usage 40 30
printf 'garbage\n' > "$B/cache/route.state"
assert_eq "$(ckpt s7)" "" "a broken kept line is worked out again"
rm -f "$B/cache/usage.json"
assert_eq "$(ckpt s8)" "" "no usage at all: quiet"

# 5 · old readings still ask cswap for new ones (at most once in 20 s), fresh ones do not
mkdir -p "$HOME/cs"; printf '#!/bin/bash\necho "$*" >> "%s/cswap.n"\n' "$HOME" > "$HOME/cs/cswap"; chmod +x "$HOME/cs/cswap"
ask() { : > "$HOME/cswap.n"; rm -f "$B/cache/.usage-refresh.at"; input "$1" | SWAP_NO_REFRESH='' PATH="$HOME/cs:$PATH" "$SG" checkpoint --hook > /dev/null
  local i=0; while [ ! -s "$HOME/cswap.n" ] && [ "$i" -lt "$2" ]; do sleep 0.1; i=$((i + 1)); done; cat "$HOME/cswap.n"; }
usage 40 30 400
assert_eq "$(ask s9 50)" "list --json" "a 7-minute-old reading asks for a new one"
usage 40 30
assert_eq "$(ask s10 10)" "" "a fresh reading does not"
rm -rf "$HOME"
finish
