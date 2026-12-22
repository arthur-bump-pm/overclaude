#!/bin/bash
# swap-guard ratelimit (StopFailure hook): instant swap on a usage cap, against a stub cswap.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 2

STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/cswap" <<'EOF'
#!/bin/bash
case "$1" in
  list)   printf '%s\n' "$STUB_LIST" ;;
  switch) echo "switch $2" >> "$HOME/switched"
          if [ -n "${STUB_NOOP:-}" ]; then echo '{"switched":false,"reason":"already-active"}'; else echo '{"switched":true}'; fi
          exit "${STUB_SW_RC:-0}" ;;
  *) exit 9 ;;
esac
EOF
chmod +x "$STUB/cswap"
export PATH="$STUB:$PATH"

FUT="$(iso_in 86400)"; PAST="$(iso_in -60)"
acct() { # acct <n> <alias> <status> <5h> <week> <fable> [fable-reset] [extra-json]
  printf '{"number":%s,"email":"%s@example.com","alias":"%s","active":%s,"usageStatus":"%s","usage":{"fiveHour":{"pct":%s,"resetsAt":"%s"},"sevenDay":{"pct":%s,"resetsAt":"%s"},"scoped":[{"name":"Fable","pct":%s,"resetsAt":"%s"}]}%s}' \
    "$1" "$2" "$2" "$([ "$1" = 2 ] && echo true || echo false)" "$3" "$4" "$FUT" "$5" "$FUT" "$6" "${7:-$FUT}" "${8:-}"
}
list_of() { printf '{"activeAccountNumber":2,"accounts":[%s]}' "$(IFS=,; echo "$*")"; }
CAP="You've reached your Fable limit · resets Thu 09:00"
hit() { # hit <sid> <message> [error] — run the hook, capture rc + stderr
  rm -f "$HOME/stderr"
  printf '{"session_id":"%s","error":"%s","last_assistant_message":"%s"}' "$1" "${3:-rate_limit}" "$2" |
    "$SG" ratelimit --no-notify 2> "$HOME/stderr"; rc=$?
}
switches() { cat "$HOME/switched" 2>/dev/null | tr '\n' ';'; }
lastlog() { tail -n 1 "$HOME/.claude-swap-backup/auto.log" | jq -r "$1"; }
reset_state() { rm -f "$HOME/switched" "$HOME/.claude-swap-backup/ratelimit-last.json" "$HOME/.claude-swap-backup/ratelimit-capped.json" "$HOME/.claude-swap-backup/ctx/"*.rlwake; }

export STUB_LIST="$(list_of "$(acct 1 work ok 10 20 5)" "$(acct 2 personal ok 40 60 100)")"

hit s1 "API Error: Rate limit reached"
assert_eq "$(switches)" "" "transient 429 never switches"
assert_eq "$(lastlog .reason)" "transient-429" "transient 429 logged as ignored"

hit s1 "$CAP" overloaded
assert_eq "$(switches)" "" "a non-rate-limit error is ignored"

hit s1 "$CAP"
assert_eq "$(switches)" "switch 1;" "usage cap → switched to the account with room"
assert_eq "$rc" "2" "exit 2 wakes the stopped session (asyncRewake)"
assert_contains "$(cat "$HOME/stderr")" "switched from personal to work" "wake text names both accounts"
assert_contains "$(cat "$HOME/stderr")" "Fable 5%" "wake text includes the limit that triggered"
assert_eq "$(lastlog .model)" "Fable" "the capped model is parsed from the message"
assert_eq "$(jq -r .to "$HOME/.claude-swap-backup/ratelimit-last.json")" "1" "last swap recorded"

hit s2 "$CAP"
assert_eq "$(switches)" "switch 1;" "a second session within the cooldown reuses the swap"
assert_eq "$(lastlog .action)" "reused" "reuse is logged"
assert_eq "$rc" "2" "the second session is woken too"

# Loop guard: same session, cooldown over, still capped → switch again but no second wake.
jq '.ts = 1' "$HOME/.claude-swap-backup/ratelimit-last.json" > "$HOME/t" && mv "$HOME/t" "$HOME/.claude-swap-backup/ratelimit-last.json"
hit s1 "$CAP"
assert_eq "$rc" "0" "a session is woken at most once per 10 minutes"

reset_state
"$SG" auto instant off >/dev/null
hit s1 "$CAP"
assert_eq "$(switches)" "" "instant swap off → no switch"
assert_eq "$(lastlog .reason)" "instant-swap-off" "off is logged"
assert_eq "$("$SG" auto instant status | jq -r .instantSwap)" "false" "instant status reports off"
"$SG" auto instant on >/dev/null

reset_state
STUB_LIST="$(list_of "$(acct 1 work ok 10 20 100)" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "" "every other account capped on that model → no switch"
assert_eq "$(lastlog .reason)" "no-account-with-room" "no room is logged"

reset_state
STUB_LIST="$(list_of "$(acct 1 work ok 10 20 100 "$PAST")" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "switch 1;" "a window whose reset passed counts as empty"

reset_state
STUB_LIST="$(list_of "$(acct 1 work relogin_required 0 0 0)" "$(acct 3 side ok 50 50 50 "" ',"disabled":true')" "$(acct 4 api api_key 0 0 0)" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "" "dead, disabled and API-key accounts are never targets"

reset_state
STUB_LIST="$(list_of "$(acct 1 work ok 10 90 5)" "$(acct 3 side ok 10 30 5)" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "switch 3;" "the account with the most room wins"

reset_state
STUB_LIST="$(list_of "$(acct 1 work ok 30 50 40)" "$(acct 3 side ok 30 50 10)" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "switch 3;" "tie on the binding window → the account with more of the capped model left (A3)"

reset_state
STUB_SW_RC=1 hit s1 "$CAP"
assert_eq "$(lastlog .action)" "error" "a failed switch is logged as an error"
assert_eq "$rc" "0" "a failed switch never wakes the session"

reset_state
NOSCOPE='{"number":1,"email":"work@example.com","alias":"work","active":false,"usageStatus":"ok","usage":{"fiveHour":{"pct":10},"sevenDay":{"pct":20},"scoped":[]}}'
STUB_LIST="$(list_of "$NOSCOPE" "$(acct 3 side ok 50 50 5)" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "switch 1;" "an account with no data for that model still counts (as 0%), not dropped"

reset_state
STUB_NOOP=1 hit s1 "$CAP"
assert_eq "$(lastlog .action)" "error" "cswap's switched:false no-op is not reported as a switch"
assert_eq "$rc" "0" "a no-op switch never wakes the session"

# No ping-pong: after work capped on Fable, a later cap elsewhere must not hop back onto work.
reset_state
hit s1 "$CAP"
assert_eq "$(jq -r '.[0].slot' "$HOME/.claude-swap-backup/ratelimit-capped.json")" "2" "the capped account is remembered until its reset"
rm -f "$HOME/switched" "$HOME/.claude-swap-backup/ratelimit-last.json" "$HOME/.claude-swap-backup/ctx/"*.rlwake
echo '[{"slot":"1","model":"Fable","until":9999999999}]' > "$HOME/.claude-swap-backup/ratelimit-capped.json"
hit s3 "$CAP"
assert_eq "$(switches)" "" "an account still capped on that model is never a target, whatever the cache says"

# A reset coupon on the capped account: its reset date stays, so the mark alone would keep
# it out for the rest of the week. A reading taken after the cap, well under it, lifts it.
reset_state
mark() { printf '[{"slot":"1","model":"Fable","until":9999999999,"at":%s,"pct":%s}]' "$1" "$2" > "$HOME/.claude-swap-backup/ratelimit-capped.json"; }
at="$(date +%s)"; later="$(date -u -r $((at + 60)) +%Y-%m-%dT%H:%M:%SZ)"; earlier="$(date -u -r $((at - 60)) +%Y-%m-%dT%H:%M:%SZ)"
mark "$at" 100
STUB_LIST="$(list_of "$(acct 1 work ok 10 0 0 "$FUT" ",\"usageFetchedAt\":\"$later\"")" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "switch 1;" "an account a coupon emptied is a target again"
reset_state; mark "$at" 100
STUB_LIST="$(list_of "$(acct 1 work ok 10 0 0 "$FUT" ",\"usageFetchedAt\":\"$earlier\"")" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "" "not on a reading from before the cap"
reset_state; mark "$at" 98
STUB_LIST="$(list_of "$(acct 1 work ok 10 20 95 "$FUT" ",\"usageFetchedAt\":\"$later\"")" "$(acct 2 personal ok 40 60 100)")" hit s1 "$CAP"
assert_eq "$(switches)" "" "nor when it has hardly moved"
reset_state
hit s1 "$CAP"
assert_eq "$(jq -c '.[0] | [.pct, (.at | type)]' "$HOME/.claude-swap-backup/ratelimit-capped.json")" '[100,"number"]' "the mark keeps what the limit read when it was hit"

reset_state
out=$(printf '{"session_id":"s1","error":"rate_limit","last_assistant_message":"%s"}' "$CAP" | "$SG" ratelimit --dry-run --print --no-notify)
assert_eq "$(printf '%s' "$out" | jq -r .action)" "would-switch" "dry run reports the decision"
assert_eq "$(switches)" "" "dry run never switches"

# The stopped session is told which of its artifacts stay on the account it left.
reset_state
mkdir -p "$HOME/.claude-swap-backup/artifacts"
jq -cn '{ts:1, kind:"publish", artifact_id:"zz1", url:"https://claude.ai/code/artifact/zz1", title:"Scratch analysis",
  account:"personal@example.com", slot:"2", sessionId:"s5"}' > "$HOME/.claude-swap-backup/artifacts/index.jsonl"
hit s5 "$CAP"
assert_contains "$(cat "$HOME/stderr")" "this session moved from personal to work" "the wake names the account change"
assert_contains "$(cat "$HOME/stderr")" "Scratch analysis" "and the artifact left behind"
assert_eq "$(cat "$HOME/.claude-swap-backup/ctx/s5.acct")" "1" "and marks it told, so the next prompt doesn't repeat it"
write_seq 1   # what the real cswap switch records (the .acct mark exists: asserted above)
assert_absent "$(printf '{"session_id":"s5"}' | "$SG" budget --hook 2>/dev/null)" "moved from" "the next prompt stays quiet"
write_seq 2
rm -f "$HOME/.claude-swap-backup/artifacts/index.jsonl"

# A `swap-guard token run` job bills its token's account: its cap never moves the login here.
reset_state
printf '{"session_id":"t1","error":"rate_limit","last_assistant_message":"%s"}' "$CAP" | CLAUDE_CODE_OAUTH_TOKEN=x "$SG" ratelimit --no-notify 2>/dev/null
assert_eq "$(switches)" "" "a token job's cap never switches the logged-in account"
assert_eq "$(lastlog .reason)" "token-session" "and is logged as skipped"

# With other Macs registered, a swap here also starts a fleet swap (background),
# unless SWAP_NO_FLEET_SWAP is set.
echo '{"hosts":[{"name":"w1"}]}' > "$HOME/.claude-swap-backup/fleet.json"
printf '#!/bin/bash\necho "$*" >> "$HOME/ssh-calls"\nexit 255\n' > "$STUB/ssh"; chmod +x "$STUB/ssh"
reset_state
SWAP_NO_FLEET_SWAP=1 hit s1 "$CAP"
sleep 2
assert_eq "$(switches):$([ -s "$HOME/ssh-calls" ] && echo ssh || echo none)" "switch 1;:none" "SWAP_NO_FLEET_SWAP: swap here, other Macs untouched"
reset_state
hit s1 "$CAP"
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$HOME/ssh-calls" ] && break; sleep 0.5; done
assert_contains "$(cat "$HOME/ssh-calls" 2>/dev/null)" "w1" "otherwise the other Macs are checked for a fleet swap"
"$SG" fleet auto off >/dev/null; rm -f "$HOME/ssh-calls"; reset_state
hit s1 "$CAP"; sleep 2
assert_eq "$(switches):$([ -s "$HOME/ssh-calls" ] && echo ssh || echo none)" "switch 1;:none" "fleet auto off (remembered): swap here, other Macs untouched"
assert_eq "$("$SG" fleet auto on | jq -r .fleetAuto)" "true" "fleet auto on undoes it"
rm -f "$HOME/.claude-swap-backup/fleet.json"

rm -rf "$HOME"
finish
