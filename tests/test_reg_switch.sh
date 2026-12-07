#!/bin/bash
# swap-guard switch: the one switching command (1.15). It refuses a dead or ending
# login always and busy sessions unless --force, switches with cswap, and records the
# switch the same way as Huddle's Move (fleet move local → fleet take), another Mac's
# instant swap (fleet follow) and instant swap here: one last-switch record, one log
# row, one history row; it notifies (Huddle's Move doesn't: Huddle shows its own).
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
B="$HOME/.claude-swap-backup"
cat > "$B/sequence.json" <<'J'
{"activeAccountNumber": 1, "sequence": [1, 2, 3, 4],
 "accounts": {"1": {"email": "work@example.com", "alias": "work"}, "2": {"email": "spare@example.com", "alias": "spare"},
              "3": {"email": "dead@example.com", "alias": "dead"}, "4": {"email": "ending@example.com", "alias": "ending"}}}
J
STUB="$HOME/stubbin"; mkdir -p "$STUB"; echo 1 > "$HOME/active"
cat > "$STUB/cswap" <<'S'
#!/bin/bash
a="$(cat "$HOME/active")"
acct() { printf '{"number":%s,"email":"%s","alias":"%s","active":%s,"usageStatus":"%s","usage":{"fiveHour":{"pct":5},"sevenDay":{"pct":5}}}' "$1" "$2" "$3" "$([ "$a" = "$1" ] && echo true || echo false)" "$4"; }
case "$1" in
  list) printf '{"activeAccountNumber":%s,"accounts":[%s,%s,%s,%s]}\n' "$a" "$(acct 1 work@example.com work ok)" "$(acct 2 spare@example.com spare ok)" \
          "$(acct 3 dead@example.com dead relogin_required)" "$(acct 4 ending@example.com ending ok)";;
  switch) echo "$2" >> "$HOME/switched"; echo "$2" > "$HOME/active"; echo '{"switched":true,"reason":"switched","warnings":["a heads-up"]}';;
esac
S
printf '#!/bin/bash\necho "$*" >> "$HOME/notified"\n' > "$STUB/osascript"
chmod +x "$STUB/cswap" "$STUB/osascript"
export PATH="$STUB:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1
# Account 4's login ends in 10 minutes.
printf '{"checkedAt":%s,"accounts":[{"slot":"4","email":"ending@example.com","endsAt":%s}]}' "$(date +%s)" "$(( $(date +%s) + 600 ))" > "$B/cache/logins.json"
n_sw() { [ -f "$HOME/switched" ] && wc -l < "$HOME/switched" | tr -d ' ' || echo 0; }

# --- usage ---------------------------------------------------------------------------
"$SG" switch >/dev/null 2>&1; assert_eq "$?" "2" "no account → usage, exit 2"
"$SG" switch spare --frce >/dev/null 2>&1; assert_eq "$?" "2" "a misspelt option is refused, not ignored"
assert_contains "$("$SG" help)" "switch <account> [--force] [--json]" "help lists the switch command"

# --- a switch: by alias, JSON, recorded, notified --------------------------------------
o="$("$SG" switch spare --json)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -c '{switched,from,to,by}'),$rc" '{"switched":true,"from":"work@example.com","to":"spare@example.com","by":"you"},0' "switch by alias: JSON with from/to emails"
assert_eq "$(printf '%s' "$o" | jq -c .warnings)" '["a heads-up"]' "cswap's warnings come through"
assert_eq "$(jq -r '[.from, .to, .source, .fromEmail, .toEmail] | join(",")' "$B/ratelimit-last.json")" "1,2,you,work@example.com,spare@example.com" "the last-switch record (with emails, for an Undo)"
assert_eq "$(jq -c 'select(.action == "switched") | {source, from, to}' "$B/auto.log")" '{"source":"you","from":"1","to":"2"}' "one switched row in auto.log"
assert_eq "$(grep -c '"ev":"swap"' "$B/usage-history.jsonl")" "1" "one history row"
assert_contains "$(tail -n 1 "$B/usage-history.jsonl")" '"by":"you"' "the history says you did it"
assert_eq "$(wc -l < "$HOME/notified" | tr -d ' ')" "1" "one notification"
assert_contains "$(cat "$HOME/notified")" "Switched from work to spare" "naming both accounts"
assert_contains "$(cat "$HOME/notified")" 'with title "overclaude"' "under the one overclaude title"

# --- text mode, by number and by email; already active ---------------------------------
t="$("$SG" switch 1 --no-notify)"; rc=$?
assert_contains "$t,$rc" "Switched this Mac from spare to work." "text mode: one plain sentence"
assert_contains "$t" "Heads-up: a heads-up" "text mode: warnings as heads-up lines"
assert_eq "$(wc -l < "$HOME/notified" | tr -d ' ')" "1" "--no-notify posts nothing"
o="$("$SG" switch work@example.com --json)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -r .reason),$rc" "already-active,0" "already on it: a no-op, exit 0"
assert_contains "$("$SG" switch work)" "Already on work" "text mode says so"

# --- refusals ----------------------------------------------------------------------------
before="$(n_sw)"
o="$("$SG" switch dead --force --json)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -r .reason),$rc" "relogin-required,1" "a dead login is refused, even with --force"
assert_contains "$(printf '%s' "$o" | jq -r .detail)" "swap-guard login 3" "with the safe re-login in the detail"
o="$("$SG" switch ending --force --json)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "login-ending" "a login ending within hours is refused, even with --force"
o="$("$SG" switch nobody --json)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "target-not-logged-in-here" "an unknown account is refused"
assert_contains "$("$SG" switch nobody)" "Not switched (target-not-logged-in-here)" "text mode: why"

# A live busy session: a process named claude + a registry file saying busy.
ln -s /bin/sleep "$HOME/claude"; "$HOME/claude" 30 & BPID=$!
printf '{"pid":%s,"sessionId":"s1","cwd":"/x","status":"busy","kind":"interactive"}' "$BPID" > "$HOME/.claude/sessions/$BPID.json"
o="$("$SG" switch spare --json)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -c '[.reason, (.busy | length)]'),$rc" '["busy",1],1' "busy sessions refuse a switch, with the busy table"
assert_contains "$("$SG" switch spare)" "swap-guard switch spare --force" "text mode: how to switch anyway"
assert_eq "$(n_sw)" "$before" "none of the refusals switched"
o="$("$SG" switch spare --force --json --no-notify)"
assert_eq "$(printf '%s' "$o" | jq -c '[.switched, .preflight]')" '[true,"busy"]' "--force switches past busy sessions"
kill "$BPID" 2>/dev/null; wait "$BPID" 2>/dev/null

# --- Huddle's Move goes through the same core: same records, no notification --------------
rm -f "$HOME/notified"
o="$("$SG" fleet move local --to work@example.com)"
assert_eq "$(printf '%s' "$o" | jq -c '{switched,from,to}')" '{"switched":true,"from":"spare@example.com","to":"work@example.com"}' "fleet move local: the JSON shape Huddle parses"
assert_eq "$(jq -r 'keys | join(",")' "$B/ratelimit-last.json")" "from,fromEmail,model,source,to,toEmail,ts" "the same last-switch record shape"
assert_eq "$(jq -r .source "$B/ratelimit-last.json")" "panel" "marked as the panel's"
assert_eq "$(tail -n 1 "$B/auto.log" | jq -r 'keys | join(",")')" "action,from,source,to,ts" "the same log row shape"
assert_eq "$([ -f "$HOME/notified" ] && echo yes || echo no)" "no" "Huddle's Move posts no notification (Huddle shows its own)"
o="$("$SG" fleet move local --to dead@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "relogin-required" "and the same gates"

# --- instant swap records through it too ----------------------------------------------------
rm -f "$B/ratelimit-last.json"
printf '{"session_id":"r1","error":"rate_limit","last_assistant_message":"You have reached your usage limit"}' | "$SG" ratelimit 2>/dev/null
assert_eq "$(jq -r '[.from, .to, .source, .toEmail] | join(",")' "$B/ratelimit-last.json")" "1,2,ratelimit,spare@example.com" "instant swap leaves the same last-switch record"
assert_contains "$(tail -n 1 "$HOME/notified")" 'limit on work → switched to spare' "and notifies under the same title"
assert_contains "$(tail -n 1 "$HOME/notified")" 'with title "overclaude"' "the one overclaude title"

# --- the shipped surfaces use it ------------------------------------------------------------
assert_contains "$(grep -n 'swap-guard switch' "$REPO/skills/swap/SKILL.md" | head -n 3)" "swap-guard switch" "the swap skill switches with swap-guard switch"
assert_eq "$(grep -n '^[0-9][a-z]*\. .*cswap switch' "$REPO/skills/swap/SKILL.md" "$REPO/skills/handoff/SKILL.md")" "" "no skill step runs a bare cswap switch"
assert_contains "$(grep 'cswap switch' "$REPO/skills/swap/SKILL.md")" "last resort" "cswap switch stays as the panic recipe's raw last resort"
assert_contains "$(grep -n 'swap-guard switch' "$REPO/README.md" | head -n 1)" "swap-guard switch" "README documents it"
# --- swap-guard switch over SSH (keychain locked): through the take agent (now on spare) ---
o="$(SWAP_TEST_KEYCHAIN_LOCKED=1 "$SG" switch work --json)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -r .reason),$rc" "keychain-locked,1" "locked keychain, no take agent: refused, not half-done"
"$HOME/claude" 30 & BPID=$!
printf '{"pid":%s,"sessionId":"s1","cwd":"/x","status":"busy","kind":"interactive"}' "$BPID" > "$HOME/.claude/sessions/$BPID.json"
"$SG" fleet agent on >/dev/null
o="$(SWAP_TEST_KEYCHAIN_LOCKED=1 SWAP_TAKE_WAIT=2 "$SG" switch work --json)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "busy" "locked: busy sessions are refused here, before anything is queued"
assert_eq "$(ls -A "$B/take-queue" 2>/dev/null | wc -l | tr -d ' ')" "0" "…nothing queued"
kill "$BPID" 2>/dev/null; wait "$BPID" 2>/dev/null
( SWAP_TEST_KEYCHAIN_LOCKED=1 SWAP_TAKE_WAIT=20 "$SG" switch work --json > "$HOME/q1" ) &
for _ in $(seq 1 40); do ls "$B/take-queue/"*.json >/dev/null 2>&1 && break; sleep 0.25; done
assert_eq "$(jq -c . "$B"/take-queue/*.json 2>/dev/null)" '["take","--to","work","--by","you"]' "locked: queued for the take agent as the user's own switch"
rm -f "$HOME/notified"
SWAP_TEST_KEYCHAIN_LOCKED=0 "$SG" fleet take-queue
wait
assert_eq "$(jq -c '{switched,to}' "$HOME/q1")" '{"switched":true,"to":"work@example.com"}' "…and the agent's answer comes back"
assert_contains "$(cat "$HOME/notified" 2>/dev/null)" "Switched from spare to work" "…with the notification a switch by you posts"

# --- instant swap steps over a candidate whose preflight fails ---------------------------------
new_home
B="$HOME/.claude-swap-backup"; write_seq 2
S2="$HOME/stub2"; mkdir -p "$S2"
# list: the first call (the instant swap's ranking) sees every login ok; later calls (the
# preflight of each candidate) see account 1's login dead, as if it died in between.
cat > "$S2/cswap" <<'S'
#!/bin/bash
n="$(cat "$HOME/lists" 2>/dev/null || echo 0)"; echo $((n + 1)) > "$HOME/lists"
st1=ok; [ "$n" -ge 1 ] && st1=relogin_required
acct() { printf '{"number":%s,"email":"%s@example.com","alias":"%s","active":%s,"usageStatus":"%s","usage":{"fiveHour":{"pct":%s},"sevenDay":{"pct":%s}}}' "$1" "$2" "$2" "$([ "$1" = 2 ] && echo true || echo false)" "$3" "$4" "$4"; }
case "$1" in
  list) printf '{"activeAccountNumber":2,"accounts":[%s,%s,%s]}\n' "$(acct 1 work "$st1" 5)" "$(acct 2 personal ok 100)" "$(acct 3 spare "${ST3:-ok}" 40)";;
  switch) echo "$2" >> "$HOME/switched"; echo '{"switched":true}';;
esac
S
chmod +x "$S2/cswap"
cap() { rm -f "$HOME/lists" "$HOME/switched" "$B/ratelimit-last.json"; printf '{"session_id":"r2","error":"rate_limit","last_assistant_message":"You have reached your usage limit"}' | PATH="$S2:$PATH" "$SG" ratelimit --no-notify 2>/dev/null; }
cap
assert_eq "$(cat "$HOME/switched" 2>/dev/null)" "3" "C4: the account with the most room failed its preflight, so the next one is the target"
assert_eq "$(tail -n 1 "$B/auto.log" | jq -c '[.action, .to, .skipped]')" '["switched","3",["1:relogin-required"]]' "C4: the log says which was stepped over"
ST3=relogin_required cap
assert_eq "$([ -f "$HOME/switched" ] && echo yes || echo no)" "no" "C4: nothing passes → no switch"
assert_eq "$(tail -n 1 "$B/auto.log" | jq -r .reason)" "no-account-passes-preflight" "C4: …and the log says why"
rm -rf "$HOME"
finish
