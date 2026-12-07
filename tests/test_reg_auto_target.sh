#!/bin/bash
# Regression C4: the auto tick preflights the account cswap's dry run picked, but the
# real `cswap auto --once` decides again and can land on another one. Then the
# account it really switched to is checked too, and the log says so: its own verdict,
# with the one that was preflighted.
# C4 (1.15): a landing on a dead or ending login is stepped off once, through the one
# switch core: onto the account with the most room whose preflight passes (it may be
# the one it left), else back to the one it left; each switch is recorded the same way
# (last-switch record, log row) and the user gets one notification. Never a second step.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
cat > "$HOME/.claude-swap-backup/sequence.json" <<'J'
{"activeAccountNumber": 1, "sequence": [1, 2, 3],
 "accounts": {"1": {"email": "work@example.com", "alias": "work"},
              "2": {"email": "personal@example.com", "alias": "personal"},
              "3": {"email": "spare@example.com", "alias": "spare"}}}
J
STUB="$HOME/stubbin"; mkdir -p "$STUB"
# cswap: the active slot lives in $HOME/active; `auto --once` lands on REAL_TO, `switch N`
# moves to N (or fails with SWITCH_FAIL=1). U1/U2: week % of work/personal.
cat > "$STUB/cswap" <<'S'
#!/bin/bash
a="$(cat "$HOME/active" 2>/dev/null || echo 1)"
acct() { printf '{"number":%s,"email":"%s","alias":"%s","active":%s,"usageStatus":"%s","usage":{"fiveHour":{"pct":%s},"sevenDay":{"pct":%s}}}' \
  "$1" "$2" "$3" "$([ "$a" = "$1" ] && echo true || echo false)" "$4" "$5" "$5"; }
case "$*" in
  "list --json"*) printf '{"activeAccountNumber":%s,"accounts":[%s,%s,%s]}\n' "$a" "$(acct 1 work@example.com work ok "${U1:-50}")" \
      "$(acct 2 personal@example.com personal "${S2:-ok}" "${U2:-10}")" "$(acct 3 spare@example.com spare relogin_required 0)";;
  *--dry-run*) echo "{\"event\":\"switch\",\"trigger\":\"at-limit\",\"from\":{\"number\":1},\"to\":{\"number\":2,\"email\":\"personal@example.com\"},\"warnings\":[]}";;
  "auto --once"*) echo "${REAL_TO:-2}" > "$HOME/active"
     echo "{\"event\":\"switch\",\"trigger\":\"at-limit\",\"from\":{\"number\":1},\"to\":{\"number\":${REAL_TO:-2},\"email\":\"x@example.com\"},\"warnings\":[]}";;
  "switch "*) echo "$2" >> "$HOME/switched"; [ -n "${SWITCH_FAIL:-}" ] && exit 1
     echo "$2" > "$HOME/active"; echo '{"switched":true,"reason":"switched","warnings":[]}';;
  *) exit 9;;
esac
S
printf '#!/bin/bash\necho "$*" >> "$HOME/notified"\n' > "$STUB/osascript"
chmod +x "$STUB/cswap" "$STUB/osascript"
export PATH="$STUB:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1 SWAP_NO_USAGE_HISTORY=1
B="$HOME/.claude-swap-backup"
reset() { echo 1 > "$HOME/active"; rm -f "$HOME/notified" "$HOME/switched" "$B/auto.log" "$B/ratelimit-last.json"; }

reset
o="$("$SG" auto tick)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -c '[.action, .to, .preflight, .preflightedTo, .steppedOff]'),$rc" '["switched",2,"ok",null,null],0' "control: same target, one preflight, nothing extra"
assert_eq "$(jq -r '[.from, .to, .source] | join(",")' "$B/ratelimit-last.json")" "1,2,auto" "C4: an auto switch leaves the same last-switch record as every switch"

# Landed on a dead login; personal has room: step off onto it, once.
reset
o="$(REAL_TO=3 "$SG" auto tick)"; rc=$?
assert_eq "$(printf '%s\n' "$o" | wc -l | tr -d ' ')" "1" "C4: the tick still prints one JSON line"
assert_eq "$(printf '%s' "$o" | jq -c '[.action, .to, .preflight, .preflightedTo]'),$rc" '["switched",3,"relogin-required","2"],0' \
  "a real switch to another account than the preflighted one logs that account's own verdict"
assert_eq "$(printf '%s' "$o" | jq -c '.steppedOff')" '{"to":2,"back":false}' "C4: it steps off the dead login onto the account with room"
assert_eq "$(cat "$HOME/active")" "2" "C4: and this Mac ends on it"
assert_eq "$(cat "$HOME/switched")" "2" "C4: one corrective switch, no second step"
assert_eq "$(jq -sc '[.[] | select(.action == "switched") | [.from, .to] | map(tostring) | join(">")]' "$B/auto.log")" '["1>3","3>2"]' "C4: both switches are in the log, one row each"
assert_eq "$(jq -s -r '[.[] | select(.action == "switched")][0].preflight' "$B/auto.log")" "relogin-required" "auto.log has the landing's verdict"
assert_eq "$(jq -r '[.from, .to, .source] | join(",")' "$B/ratelimit-last.json")" "3,2,auto" "C4: the last-switch record is the corrective one"
assert_eq "$(wc -l < "$HOME/notified" | tr -d ' ')" "1" "C4: one notification"
assert_contains "$(cat "$HOME/notified")" "moved on to personal" "C4: saying where it went"
assert_contains "$(cat "$HOME/notified")" "Renew spare: swap-guard login 3" "C4: and how to renew the dead one (no longer in use)"

# No other account has room: back to the one it left.
reset
o="$(REAL_TO=3 U1=100 U2=100 "$SG" auto tick)"
assert_eq "$(printf '%s' "$o" | jq -c '.steppedOff')" '{"to":1,"back":true}' "C4: nothing passes → back to the account it left"
assert_eq "$(cat "$HOME/active")" "1" "C4: this Mac is back on work"
assert_contains "$(cat "$HOME/notified")" "switched back to work" "C4: the user is told"
# Work (the one it left) still has room and personal has none: back to work, by rank.
reset
o="$(REAL_TO=3 U2=100 "$SG" auto tick)"
assert_eq "$(printf '%s' "$o" | jq -c '.steppedOff')" '{"to":1,"back":true}' "C4: the one it left can be the account with the most room"
# The corrective switch fails: still on the dead login, and the user gets its /login fix.
reset
o="$(REAL_TO=3 SWITCH_FAIL=1 "$SG" auto tick)"
assert_eq "$(printf '%s' "$o" | jq -r '.steppedOff.failed')" "switch-failed" "C4: a failed step says so"
assert_eq "$(wc -l < "$HOME/switched" | tr -d ' ')" "1" "C4: tried once, never looped"
assert_contains "$(cat "$HOME/notified" 2>/dev/null)" "needs a new login" "and the user is told"
# B3: it is the account in use now, which swap-guard login refuses: the fix is /login.
assert_contains "$(cat "$HOME/notified" 2>/dev/null)" "/login in Claude Code with the same account" "B3: the fix for the account now in use is /login"
assert_absent "$(cat "$HOME/notified" 2>/dev/null)" "swap-guard login 3" "B3: not the refused swap-guard login"
rm -rf "$HOME"
finish
