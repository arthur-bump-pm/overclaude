#!/bin/bash
# fleet take / follow from an SSH session (keychain locked): handed to the take
# agent (a LaunchAgent with a queue directory) and answered from there; refused
# when no agent is installed; withdrawn when nothing picks it up.
. "$(dirname "$0")/lib.sh"
new_home

mkdir -p "$HOME/.local/bin"; echo 1 > "$HOME/active"
cat > "$HOME/.local/bin/cswap" <<'CS'
#!/bin/bash
a="$(cat "$HOME/active")"
acct() { printf '{"number":%s,"email":"%s","alias":"%s","active":%s,"usageStatus":"ok","loginExpiresAt":"2099-01-01T00:00:00Z"}' "$1" "$2" "$3" "$([ "$a" = "$1" ] && echo true || echo false)"; }
case "$1" in
  list) printf '{"activeAccountNumber":%s,"accounts":[%s,%s]}\n' "$a" "$(acct 1 work@example.com work)" "$(acct 2 spare@example.com spare)";;
  switch) echo "$2" >> "$HOME/switched"; echo "$2" > "$HOME/active"; echo '{"switched":true,"reason":"switched","warnings":[]}';;
esac
CS
chmod +x "$HOME/.local/bin/cswap"
export PATH="$HOME/.local/bin:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1
B="$HOME/.claude-swap-backup"

# --- locked, no agent: refused, nothing switched -------------------------------------
o="$(SWAP_TEST_KEYCHAIN_LOCKED=1 "$SG" fleet take --to spare@example.com)"; rc=$?
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "keychain-locked" "over SSH without the agent: refused, not half-done"
assert_eq "$rc" "1" "exit 1"
assert_eq "$([ -f "$HOME/switched" ] && echo yes || echo no)" "no" "cswap switch never ran"
o="$(SWAP_TEST_KEYCHAIN_LOCKED=1 "$SG" fleet follow --from work@example.com --to spare@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "keychain-locked" "follow (the instant swap moving this Mac) too"

# --- agent on: a queue-directory LaunchAgent -----------------------------------------
o="$("$SG" fleet agent on)"
P="$HOME/Library/LaunchAgents/com.overclaude.take.plist"
assert_eq "$(printf '%s' "$o" | jq -r .takeAgent)" "true" "fleet agent on"
assert_eq "$(plutil -extract QueueDirectories.0 raw "$P")" "$B/take-queue" "launchd starts it when the queue gets a request"
assert_eq "$(plutil -extract ProgramArguments.2 raw "$P")" "take-queue" "and it runs fleet take-queue"

# --- locked, agent answers -------------------------------------------------------------
( SWAP_TEST_KEYCHAIN_LOCKED=1 SWAP_TAKE_WAIT=20 "$SG" fleet take --to spare@example.com --by panel > "$HOME/out1"; echo $? > "$HOME/rc1" ) &
for _ in $(seq 1 40); do ls "$B/take-queue/"*.json >/dev/null 2>&1 && break; sleep 0.25; done
assert_eq "$(jq -c . "$B"/take-queue/*.json)" '["take","--to","spare@example.com","--by","panel"]' "the request carries the same arguments"
assert_eq "$(ls -A "$B/take-queue" | grep -vc '\.json$')" "0" "only the finished request ever appears in the watched folder"
touch "$B/take-queue/.DS_Store" "$B/take-queue/x.tmp"
SWAP_TEST_KEYCHAIN_LOCKED=0 "$SG" fleet take-queue
wait
assert_eq "$(jq -c '{switched,from,to}' "$HOME/out1")" '{"switched":true,"from":"work@example.com","to":"spare@example.com"}' "the agent's answer comes back over the same call"
assert_eq "$(cat "$HOME/rc1")" "0" "exit 0"
assert_eq "$(cat "$HOME/switched")" "2" "the switch ran once, in the agent"
assert_eq "$(ls -A "$B/take-queue" | wc -l | tr -d ' ')" "0" "queue empty"
assert_eq "$(ls -A "$B/take-results" | wc -l | tr -d ' ')" "0" "answer collected"

# --- nobody picks it up: withdrawn ----------------------------------------------------
o="$(SWAP_TEST_KEYCHAIN_LOCKED=1 SWAP_TAKE_WAIT=1 "$SG" fleet take --to work@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "agent-no-answer" "no answer in time"
assert_eq "$(ls -A "$B/take-queue" | wc -l | tr -d ' ')" "0" "the request is withdrawn, so it can't switch later by surprise"
assert_eq "$(wc -l < "$HOME/switched" | tr -d ' ')" "1" "nothing more switched"

# --- a bad request is answered, not run -------------------------------------------------
printf '["rm","-rf"]' > "$B/take-queue/x.json"
"$SG" fleet take-queue
assert_eq "$(jq -r .reason "$B/take-results/x.json")" "bad-request" "only take and follow run"

o="$("$SG" fleet agent off)"
assert_eq "$([ -f "$P" ] && echo yes || echo no)" "no" "agent off removes it"

# --- the agent's plist is there but launchd has not loaded it ----------------------
# (a fake launchctl: print says "not found", bootstrap fails, as in an SSH session)
mkdir -p "$HOME/lc"
printf '#!/bin/bash\ncase "$1" in print) exit 113;; bootstrap) exit 5;; *) exit 0;; esac\n' > "$HOME/lc/launchctl"; chmod +x "$HOME/lc/launchctl"
"$SG" fleet agent on >/dev/null
s0=$(date +%s)
o="$(PATH="$HOME/lc:$PATH" SWAP_GUARD_NO_LAUNCHCTL= SWAP_TEST_KEYCHAIN_LOCKED=1 SWAP_TAKE_WAIT=20 "$SG" fleet take --to spare@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason),$(( $(date +%s) - s0 < 5 ))" "keychain-locked,1" "a plist launchd never loaded: refused at once, no 75-second wait"
assert_eq "$(ls "$B/take-queue/"*.json 2>/dev/null | wc -l | tr -d ' ')" "0" "and nothing is left queued"
"$SG" fleet agent off >/dev/null
PATH="$HOME/lc:$PATH" SWAP_GUARD_NO_LAUNCHCTL= "$SG" fleet agent on >/dev/null 2>&1; rc=$?
assert_eq "$rc,$([ -f "$P" ] && echo plist || echo none)" "1,none" "a failed bootstrap takes the plist away again"
finish
