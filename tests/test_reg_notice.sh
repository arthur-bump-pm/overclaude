#!/bin/bash
# One notice per turn (1.15). Every note a hook injects for the model reads
# "overclaude (<topic>): …", stays under ~60 words, and within one turn (since the last
# prompt) a less urgent notice is dropped once a more urgent one was injected:
# limit > memory > context > cost > loop. A dropped notice keeps its throttle unspent,
# so it comes on a later turn; same-topic notices keep their own throttles.
# Since 1.20.0 the burn guard sends no context note; ctx-watch makes one offer, at 85%,
# and since 1.20.1 only where `swap-guard handoff-offer on` was run.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"; CW="$REPO/hooks/ctx-watch.sh"
new_home
B="$HOME/.claude-swap-backup"; mkdir -p "$B/ctx"
export SWAP_GUARD_NO_LAUNCHCTL=1
write_seq 1
NOW="$(date +%s)"
usage() { # usage <week %> — account work's week
  cat > "$B/cache/usage.json" <<J
{"schemaVersion":2,"accounts":{"1":{"fetchedAt":$NOW,"lastGood":{"five_hour":{"pct":10,"resets_at":"$(iso_in 7200)"},"seven_day":{"pct":$1,"resets_at":"$(iso_in 200000)"},"scoped":[]}},
 "2":{"fetchedAt":$NOW,"lastGood":{"five_hour":{"pct":10,"resets_at":"$(iso_in 7200)"},"seven_day":{"pct":10,"resets_at":"$(iso_in 200000)"},"scoped":[]}}}}
J
}
usage 20
T="$HOME/t.jsonl"; : > "$T"
call() { jq -cn --arg id "$1" --argjson r "$2" --argjson o "${3:-100}" \
  '{type:"assistant", sessionId:"s", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:$r, cache_creation_input_tokens:0}}}' >> "$T"; }
prompt() { printf '{"session_id":"%s","prompt":"%s","transcript_path":"%s"}' "$1" "${2:-go on}" "$T" | "$SG" budget --hook; }
ctxw()   { printf '{"session_id":"%s","prompt":"go on"}' "$1" | bash "$CW"; }
ckpt()   { printf '{"session_id":"%s","tool_name":"Bash"}' "$1" | "$SG" checkpoint --hook | jq -r '.hookSpecificOutput.additionalContext // empty'; }
burn()   { jq -cn --arg t "$T" --arg s "$1" '{session_id:$s, transcript_path:$t, tool_name:"Bash"}' | "$SG" burn-guard --hook | jq -r '.hookSpecificOutput.additionalContext // empty'; }
words()  { printf '%s' "$1" | wc -w | tr -d ' '; }
ALL=""   # every notice seen, one per line, for the prefix and length checks
seen()   { [ -n "$1" ] && ALL="$ALL$1
"; printf '%s' "$1"; }

# --- limit outranks cost: the burn guard's cost note waits for the next turn ----------
prompt s1 >/dev/null
usage 96
o="$(seen "$(ckpt s1)")"
assert_contains "$o" "overclaude (limit): account work is at week 96%" "control: a limit note (checkpoint) this turn"
call c1 1000 5000000
o="$(seen "$(burn s1)")"
assert_eq "$o" "" "the same turn: a cost note (burn guard) is dropped after a limit note"
call c2 1000 100
assert_eq "$(burn s1)" "" "…and stays dropped for the rest of the turn"
b="$(seen "$(prompt s1)")"   # the next prompt brings the budget's own week-96% note (limit)…
assert_contains "$b" "overclaude (limit):" "control: the budget hook's limit note on the next prompt"
call c3 1000 100
assert_eq "$(burn s1)" "" "…so the cost note waits again"
prompt s1 >/dev/null        # a quiet prompt
call c3b 1000 100
o="$(seen "$(burn s1)")"
assert_contains "$o" "overclaude (cost): this session has used about \$10" "the next turn: the cost note comes (its level was not spent)"
assert_absent "$o" "/handoff" "the cost note offers no /handoff"

# --- same topic in one turn: not suppressed (its own doubling throttle decides) -------------
call c4 1000 5000000
o="$(seen "$(burn s1)")"
assert_contains "$o" "has used about \$20" "a second cost note in the same turn still comes (same topic)"

# --- no context note from the burn guard, however big the context ------------------------
call c5 420000
assert_eq "$(burn s1)" "" "a 420k context: no burn-guard note"

# --- a lower one injected first never blocks a higher one -------------------------------
prompt s1 >/dev/null
call u1 1000 10000000
o="$(seen "$(burn s1)")"
assert_contains "$o" "overclaude (cost): this session has used about \$40" "a cost note when nothing more urgent came this turn"
usage 97; rm -f "$B/cache/checkpoint.state"
o="$(seen "$(ckpt s1)")"
assert_contains "$o" "overclaude (limit):" "a limit note after a cost note in the same turn still comes"

# --- ctx-watch (UserPromptSubmit): one offer, at 85%; it waits when the budget hook injected a limit note
usage 20; rm -f "$B/cache/checkpoint.state"
echo '{"pct":95}' > "$B/ctx/s0.json"
assert_eq "$("$SG" handoff-offer)" '{"handoffOffer":false}' "the handoff offer is off by default"
prompt s0 >/dev/null
assert_eq "$(ctxw s0)" "" "off: ctx-watch says nothing, even at 95%"
assert_eq "$("$SG" handoff-offer on)" '{"handoffOffer":true}' "handoff-offer on"
prompt s0 >/dev/null
assert_contains "$(ctxw s0)" "Context is at 95%" "on: the offer comes (it was not spent while off)"
"$SG" handoff-offer off >/dev/null; rm -f "$B/ctx/s0.state"; prompt s0 >/dev/null
assert_eq "$(ctxw s0)" "" "off again: silent"
"$SG" handoff-offer maybe >/dev/null 2>&1; assert_eq "$?" "2" "anything else is refused"
"$SG" handoff-offer on >/dev/null
echo '{"pct":62}' > "$B/ctx/s2.json"
prompt s2 >/dev/null
assert_eq "$(ctxw s2)" "" "ctx-watch says nothing at 62%"
echo '{"pct":80}' > "$B/ctx/s2.json"
assert_eq "$(ctxw s2)" "" "…nor at 80%"
echo '{"pct":86}' > "$B/ctx/s2.json"
prompt s2 >/dev/null; usage 92
b="$(seen "$(prompt s2)")"
assert_contains "$b" "overclaude (limit): Account work:" "control: the budget hook's band note (a new band)"
assert_eq "$(ctxw s2)" "" "ctx-watch, after it in the same turn: dropped"
assert_eq "$(jq -r '.fired // 0' "$B/ctx/s2.state" 2>/dev/null || echo 0)" "0" "…and its 85% offer is not spent"
prompt s2 >/dev/null
o="$(seen "$(ctxw s2)")"
assert_contains "$o" "overclaude (context): Context is at 86%" "the next prompt: ctx-watch fires"
assert_contains "$o" "OFFER /handoff" "ctx-watch offers /handoff"
assert_contains "$o" "only if they accept in their own message" "…with the consent gate"
prompt s2 >/dev/null
assert_eq "$(ctxw s2)" "" "…once: the next prompt at 86% hears nothing"
printf '{"fired":60,"bannered":60}\n' > "$B/ctx/s9.state"; echo '{"pct":70}' > "$B/ctx/s9.json"
assert_eq "$(ctxw s9)" "" "an older kit's 60% state: nothing more at 70%"
echo '{"pct":88}' > "$B/ctx/s9.json"
assert_contains "$(ctxw s9)" "Context is at 88%" "…and the one offer at 85%"
assert_eq "$(printf '{"session_id":"s9"}' | bash "$REPO/hooks/ctx-notify.sh")" "" "the Stop hook shows no context banner (1.20.0)"

# --- a suppression lasts at most 10 minutes inside one turn ----------------------------------
printf '%s turn\n%s limit -\n' "$(( $(date +%s) - 900 ))" "$(( $(date +%s) - 700 ))" > "$B/ctx/s3.notice"
usage 20
call c6 1000 100
o="$(burn s3)"
assert_contains "$o" "overclaude (cost):" "a limit note older than 10 minutes no longer holds a cost note back"

# …measured from the turn's FIRST note of that topic: a limit note that repeats (the 97%
# route note every 5 min, a new checkpoint band) does not extend it.
printf '0 turn\n%s limit -\n' "$(( $(date +%s) - 700 ))" > "$B/ctx/s7.notice"
usage 97; rm -f "$B/cache/checkpoint.state"
assert_contains "$(ckpt s7)" "overclaude (limit):" "control: a fresh limit note in the same turn"
: > "$T"; call f1 1000 5000000
assert_contains "$(burn s7)" "overclaude (cost):" "a repeated limit note does not restart the 10 minutes"
usage 20; rm -f "$B/cache/checkpoint.state"

# ctx-watch runs beside the budget hook and usually first: only the last few seconds'
# records count for it (older ones are the previous turn's, before the budget hook
# starts the new one).
echo '{"pct":86}' > "$B/ctx/s8.json"
printf '0 turn\n%s limit -\n' "$(( $(date +%s) - 60 ))" > "$B/ctx/s8.notice"
assert_contains "$(ctxw s8)" "overclaude (context):" "ctx-watch is not held back by the previous turn's limit note"

# --- loop: the least urgent; dropped, the next identical failure says it -------------------------
"$SG" loop-guard on >/dev/null
lfail() { printf '{"session_id":"s6","tool_name":"Bash","tool_input":{"command":"make"},"error":"boom"}' | "$SG" loop-guard --hook 2> "$HOME/lerr"; }
prompt s6 >/dev/null; usage 97; rm -f "$B/cache/checkpoint.state"; ckpt s6 >/dev/null
lfail; lfail; lfail; rc=$?
assert_eq "$rc,$(cat "$HOME/lerr")" "0," "a loop note after a limit note in the same turn: dropped"
prompt s6 >/dev/null; prompt s6 >/dev/null   # (the first brings the budget's week-97% note)
lfail; rc=$?
assert_eq "$rc" "2" "the next identical failure (next turn) says it"
o="$(seen "$(cat "$HOME/lerr")")"
assert_contains "$o" "overclaude (loop): this exact Bash call has now failed the same way 3 times" "…as the third repeat"

# --- memory gate: never dropped, and it counts as this turn's memory notice ------------------------
# (the gate and the memory nudges are covered in test_mem.sh; here only the prefix)
assert_contains "$(grep -o 'overclaude (memory): this Mac is critically low on memory (\$(jq' "$SG")" "overclaude (memory):" "the memory gate's refusal uses the prefix"

# --- every notice: the one prefix style, under ~60 words ---------------------------------------
while IFS= read -r line; do
  [ -n "$line" ] || continue
  case "$line" in "overclaude (limit): "*|"overclaude (memory): "*|"overclaude (context): "*|"overclaude (cost): "*|"overclaude (loop): "*|"overclaude (handoff): "*) pass;;
    *) fail "every notice starts overclaude (<topic>):" "$line";; esac
  # A limit note may carry the 97% route note too (both limit): count each sentence group.
  n="$(words "$line")"; [ "$n" -le 62 ] && pass || fail "every notice is under ~60 words" "$n: $line"
done <<EOF
$ALL
EOF
for pat in "overclaude (memory): this Mac is critically low on memory (%s)" "overclaude (memory): memory on this Mac is getting tight (%s)"; do
  t="$(grep -o "printf '$(printf '%s' "$pat" | sed 's/[()%]/./g')[^']*'" "$SG" | head -n 1)"
  [ -n "$t" ] && [ "$(words "$t")" -le 60 ] && pass || fail "the memory note is under ~60 words: $pat" "$(words "$t")"
done
rm -rf "$HOME"
finish
