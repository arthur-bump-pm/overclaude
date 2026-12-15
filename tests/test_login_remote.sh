#!/bin/bash
# swap-guard login <account> --host <mac>: a login on another Mac, signed in from this
# one. That Mac's login agent runs the sign-in (fleet login-start/status/cancel/queue)
# and saves its link; this Mac tunnels the sign-in's port and opens the link here.
. "$(dirname "$0")/lib.sh"
new_home
export SWAP_GUARD_NO_LAUNCHCTL=1
H="$HOME"                       # this Mac (the hub)
R="$H/hosts/w1"                 # the other Mac (the worker), its own HOME
mkdir -p "$R/.claude-swap-backup/cache" "$R/.local/bin" "$R/Library/LaunchAgents"
HOME="$R" write_seq 2           # 1=work (dead there), 2=personal (live there)
ln -sf "$SG" "$R/.local/bin/swap-guard"
printf '{"hosts":[{"name":"w1"},{"name":"old"}]}' > "$H/.claude-swap-backup/fleet.json"
write_seq 2                     # the hub knows the same aliases

STUB="$H/stubbin"; mkdir -p "$STUB"
cat > "$STUB/cswap" <<'EOF'
#!/bin/bash
case "$1" in
  list) echo '{"activeAccountNumber":2,"accounts":[{"number":1,"active":false},{"number":2,"active":true}]}' ;;
  add)  echo "cswap $* cfg=${CLAUDE_CONFIG_DIR:-default}" >> "$HOME/calls"
        S="$HOME/.claude-swap-backup/sequence.json"
        jq --arg t "$(date +%s)$RANDOM" '.lastUpdated = $t' "$S" > "$S.t" && mv "$S.t" "$S" ;;
esac
exit 0
EOF
# Like the real sign-in: hands the link to $BROWSER, listens through a child process,
# and finishes once the page answers (here: once the file signed-in appears).
cat > "$STUB/claude" <<'EOF'
#!/bin/bash
case "$1 $2" in
  "auth login")
    echo "claude auth login ${*:3} cfg=${CLAUDE_CONFIG_DIR:-default}" >> "$HOME/calls"
    echo $$ > "$HOME/claude.pid"
    sleep 300 & echo $! > "$HOME/claude-child.pid"
    [ -n "${BROWSER:-}" ] && "$BROWSER" "${STUB_LINK_START:-https://claude.com/cai/oauth/authorize?}code=true&redirect_uri=http%3A%2F%2Flocalhost%3A${STUB_PORT:-51234}%2Fcallback&state=s"
    while [ ! -f "$HOME/signed-in" ]; do sleep 0.2; done
    kill "$(cat "$HOME/claude-child.pid")" 2>/dev/null
    exit 0 ;;
  "auth status") printf '{"loggedIn":true,"email":"%s"}\n' "${STUB_AS:-work@example.com}" ;;
esac
EOF
cat > "$STUB/security" <<'EOF'
#!/bin/bash
echo "security $*" >> "$HOME/calls"
exit 44
EOF
# The hub's port checks: "is it free here?" (no -p) and "does the tunnel listen?" (-p).
cat > "$STUB/lsof" <<'EOF'
#!/bin/bash
case " $* " in
  *" -p "*) [ -n "${STUB_TUNNEL_FAIL:-}" ] && exit 1; exit 0 ;;
  *) [ -n "${STUB_PORT_BUSY:-}" ] && exit 0; exit 1 ;;
esac
EOF
# ssh: -N is the tunnel (a long sleep, pid recorded); otherwise the command runs on the
# worker; a login-start there also starts its login agent, as launchd would.
cat > "$STUB/ssh" <<STUBEOF
#!/bin/bash
tunnel=0
while [ \$# -gt 0 ] && [ "\$1" != "--" ]; do [ "\$1" = -N ] && tunnel=1; shift; done; shift
h="\$1"; shift
case "\$h" in
  w1)
    if [ "\$tunnel" = 1 ]; then echo \$\$ > "$H/tunnel.pid"; [ -n "\${STUB_TUNNEL_FAIL:-}" ] && { echo "bind failed" >&2; exit 255; }; exec sleep 300; fi
    HOME="$R" OVERCLAUDE_MAC_NAME=w1 PATH="$R/.local/bin:\$PATH" bash -c "\$*"; rc=\$?
    case "\$*" in *login-start*) ( HOME="$R" OVERCLAUDE_MAC_NAME=w1 PATH="$R/.local/bin:\$PATH" swap-guard fleet login-queue </dev/null >/dev/null 2>&1 & ) ;; esac
    exit \$rc ;;
  old) echo "usage: swap-guard fleet ..." >&2; exit 2 ;;
  *) exit 255 ;;
esac
STUBEOF
chmod +x "$STUB"/*
export PATH="$STUB:$PATH"
cat > "$H/open-link" <<EOF
#!/bin/bash
printf '%s\n' "\$1" > "$H/opened"
: > "$R/signed-in"
EOF
chmod +x "$H/open-link"

w() { HOME="$R" OVERCLAUDE_MAC_NAME=w1 "$SG" fleet "$@"; }   # run on the worker
newest() { ls "$R/.claude-swap-backup/remote-login" | sort -t- -k1,1n -k2,2n | tail -n 1; }   # ids start with the time
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && echo alive || echo gone; }
wait_state() { # wait_state <id> <state> — up to ~10 s
  local i=0
  while [ "$i" -lt 50 ]; do [ "$(w login-status "$1" | jq -r .state)" = "$2" ] && return 0; sleep 0.2; i=$((i + 1)); done
  return 1
}

# --- the worker: start, status, refusals -----------------------------------------
o="$(w login-start 'x;rm')"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "bad-arguments" "unsafe account names are refused"
o="$(w login-start nobody@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "unknown-target" "an account that Mac doesn't have is refused"
o="$(w login-start personal@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "target-is-live" "the account that Mac is on is refused (its token is in use)"
o="$(w login-start work@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "login-agent-missing" "without the login agent it says so instead of waiting"
assert_contains "$(printf '%s' "$o" | jq -r .detail)" "overclaude install" "with the fix"

o="$(HOME="$R" OVERCLAUDE_MAC_NAME=w1 "$SG" fleet agent on)"
assert_eq "$(printf '%s' "$o" | jq -r '[.takeAgent, .loginAgent] | join(",")')" "true,true" "fleet agent on sets up the login agent with the take agent"
assert_contains "$(cat "$R/Library/LaunchAgents/com.overclaude.login.plist")" "<string>login-queue</string>" "the login agent runs fleet login-queue"
assert_contains "$(cat "$R/Library/LaunchAgents/com.overclaude.login.plist")" "$R/.claude-swap-backup/login-queue" "started by its own queue folder"
assert_contains "$(cat "$R/Library/LaunchAgents/com.overclaude.take.plist")" "take-launchd.err" "the take agent keeps its error log"
assert_eq "$(plutil -lint "$R/Library/LaunchAgents/com.overclaude.login.plist" >/dev/null && echo ok)" "ok" "the plist is valid"

o="$(w login-start WORK@example.com)"
id="$(printf '%s' "$o" | jq -r .id)"
assert_eq "$(printf '%s' "$o" | jq -r .slot)" "1" "a sign-in is queued for that Mac's own slot (addresses match in any case)"
assert_eq "$(ls "$R/.claude-swap-backup/login-queue")" "$id.json" "the request is in the login agent's queue"
assert_eq "$(w login-status "$id" | jq -r .state)" "queued" "status: queued"
o="$(w login-start work@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "login-busy" "one sign-in at a time"
o="$(w login-cancel "$id")"
assert_eq "$(printf '%s' "$o" | jq -r .cancelled)" "true" "a queued sign-in can be cancelled"
assert_eq "$(ls "$R/.claude-swap-backup/login-queue" | wc -l | tr -d ' ')" "0" "and leaves the queue"
assert_eq "$(w login-status "$id" | jq -c '[.state, .result.error]')" '["failed","login-cancelled"]' "status: failed, cancelled"
assert_eq "$(w login-status '../x' | jq -r .error)" "bad-arguments" "ids with odd characters are refused"
assert_eq "$(w login-status 123-4 | jq -r .state)" "unknown" "an unknown id says so"

# --- the worker: a whole sign-in ---------------------------------------------------
: > "$R/calls"
id="$(w login-start work@example.com | jq -r .id)"
( HOME="$R" OVERCLAUDE_MAC_NAME=w1 "$SG" fleet login-queue >/dev/null 2>&1 ) & QP=$!
wait_state "$id" waiting; st="$(w login-status "$id")"
assert_eq "$(printf '%s' "$st" | jq -r .state)" "waiting" "status: waiting, once the sign-in listens"
assert_eq "$(printf '%s' "$st" | jq -r .port)" "51234" "with the port the page answers to"
assert_contains "$(printf '%s' "$st" | jq -r .link)" "redirect_uri=http%3A%2F%2Flocalhost%3A51234" "and the link"
assert_contains "$(cat "$R/calls")" "claude auth login --email work@example.com cfg=$R/.claude-swap-backup/login." "it signs in in a throwaway profile, as a local login does"
: > "$R/signed-in"; wait "$QP"; rm -f "$R/signed-in"
st="$(w login-status "$id")"
assert_eq "$(printf '%s' "$st" | jq -c '[.state, .result.loggedIn, .result.slot, .result.liveUntouched]')" '["done","work@example.com","1",true]' "status: done, with the login's result"
assert_contains "$(cat "$R/calls")" "cswap add --slot 1 cfg=$R/.claude-swap-backup/login." "the new login is registered in that Mac's slot"
assert_eq "$(ls "$R/.claude-swap-backup/remote-login/$id" | grep -c -E '^(link|open-link|running)$')" "0" "the link and the helper are removed"
assert_eq "$(ls -d "$R"/.claude-swap-backup/login.* 2>/dev/null | wc -l | tr -d ' ')" "0" "the throwaway profile is removed"

# --- the worker: nobody signs in, or a cancel while waiting ------------------------
: > "$R/calls"
id="$(w login-start work@example.com | jq -r .id)"
HOME="$R" OVERCLAUDE_MAC_NAME=w1 SWAP_RLOGIN_DEADLINE=2 "$SG" fleet login-queue >/dev/null 2>&1
st="$(w login-status "$id")"
assert_eq "$(printf '%s' "$st" | jq -c '[.state, .result.error]')" '["failed","login-timeout"]' "a sign-in nobody finishes ends at the deadline"
assert_eq "$(alive "$(cat "$R/claude.pid")")" "gone" "the sign-in is stopped"
assert_eq "$(alive "$(cat "$R/claude-child.pid")")" "gone" "and what it started (its listener)"
assert_eq "$(ls -d "$R"/.claude-swap-backup/login.* 2>/dev/null | wc -l | tr -d ' ')" "0" "the throwaway profile is removed"
assert_contains "$(cat "$R/calls")" "security delete-generic-password -s Claude Code-credentials-" "and its keychain item"
assert_absent "$(cat "$R/calls")" "cswap add --slot" "nothing was registered"

id="$(w login-start work@example.com | jq -r .id)"
( HOME="$R" OVERCLAUDE_MAC_NAME=w1 "$SG" fleet login-queue >/dev/null 2>&1 ) & QP=$!
wait_state "$id" waiting
w login-cancel "$id" >/dev/null
wait "$QP"
assert_eq "$(w login-status "$id" | jq -c '[.state, .result.error]')" '["failed","login-cancelled"]' "a cancel while waiting stops the sign-in"
assert_eq "$(alive "$(cat "$R/claude-child.pid")")" "gone" "and its listener"

# The login agent stopped mid-sign-in (an update boots it out; launchd stops its whole
# process group): the request gets an answer and the sign-in stops too.
id="$(w login-start work@example.com | jq -r .id)"
HOME="$R" OVERCLAUDE_MAC_NAME=w1 perl -e 'setpgrp(0, 0); exec @ARGV' "$SG" fleet login-queue >/dev/null 2>&1 & QP=$!
wait_state "$id" waiting
kill -TERM -- "-$QP" 2>/dev/null; wait "$QP" 2>/dev/null; sleep 1
assert_eq "$(w login-status "$id" | jq -c '[.state, .result.error]')" '["failed","agent-stopped"]' "a stopped login agent answers for the sign-in it was running"
assert_eq "$(alive "$(cat "$R/claude-child.pid")")" "gone" "and the sign-in's listener stops (it can't save a login after the cleanup)"
assert_eq "$(ls -d "$R"/.claude-swap-backup/login.* 2>/dev/null | wc -l | tr -d ' ')" "0" "the throwaway profile is removed"
assert_eq "$(w login-start work@example.com | jq -r '.id // .error' | grep -c '^login-busy$')" "0" "and the next sign-in isn't blocked"
w login-cancel "$(newest)" >/dev/null

# --- this Mac: login --host --------------------------------------------------------
: > "$R/calls"
o="$(SWAP_LOGIN_OPEN="$H/open-link" SWAP_RLOGIN_POLL=1 "$SG" login work --host w1 2>"$H/err")"; rc=$?
assert_eq "$rc" "0" "login --host succeeds"
assert_eq "$(printf '%s' "$o" | jq -c '[.loggedIn, .host, .liveUntouched]')" '["work@example.com","w1",true]' "the result names the account and the Mac"
assert_contains "$(cat "$H/opened")" "redirect_uri=http%3A%2F%2Flocalhost%3A51234" "the sign-in link was opened on this Mac"
assert_contains "$(cat "$R/calls")" "cswap add --slot 1 cfg=$R/.claude-swap-backup/login." "the login was made on the other Mac"
assert_eq "$(alive "$(cat "$H/tunnel.pid")")" "gone" "the tunnel is closed afterwards"
assert_contains "$(cat "$H/err")" "sign in as work@example.com" "it says which account to sign in as"
assert_absent "$(cat "$H/calls" 2>/dev/null)" "cswap add" "nothing on this Mac was touched"
rm -f "$R/signed-in"

o="$("$SG" login work --host old 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "kit-too-old" "a Mac on an older overclaude says to update it"
assert_contains "$(printf '%s' "$o" | jq -r .detail)" "overclaude update" "with the fix"
o="$("$SG" login work --host ghost 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "not-in-fleet" "a Mac outside the fleet is refused"
o="$("$SG" login 1 --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "use-alias" "slot numbers are refused (they differ between Macs)"
o="$("$SG" login nosuch --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "unknown-target" "an unknown alias is refused"
o="$("$SG" login personal --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -c '[.error, .host]')" '["target-is-live","w1"]' "the other Mac's live account is refused there"

o="$(STUB_PORT_BUSY=1 SWAP_LOGIN_OPEN="$H/open-link" "$SG" login work --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "port-busy" "a sign-in port already in use here is refused"
sleep 2
assert_eq "$(w login-status "$(newest)" | jq -r .result.error)" "login-cancelled" "and the sign-in there is cancelled"
o="$(STUB_TUNNEL_FAIL=1 SWAP_LOGIN_OPEN="$H/open-link" "$SG" login work --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "tunnel-failed" "a tunnel that can't open says so"
sleep 2
assert_eq "$(w login-status "$(newest)" | jq -r .result.error)" "login-cancelled" "and cancels there too"

# A link that isn't Claude's sign-in page is never opened (it could carry options for
# open or Chrome).
rm -f "$H/opened"
o="$(STUB_LINK_START='--renderer-cmd-prefix=evil https://claude.com/x?' SWAP_LOGIN_OPEN="$H/open-link" "$SG" login work --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "bad-link" "a sign-in link from that Mac that isn't a Claude page is refused"
assert_eq "$([ -f "$H/opened" ] && echo opened || echo no)" "no" "and nothing is opened"
sleep 2
o="$(STUB_LINK_START='http://claude.com/x?' SWAP_LOGIN_OPEN="$H/open-link" "$SG" login work --host w1 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "bad-link" "plain http is refused too"
sleep 2

# Interrupted (Ctrl-C, or Huddle's Cancel): the sign-in there stops, the tunnel closes.
rm -f "$H/opened"
SWAP_LOGIN_OPEN=true SWAP_RLOGIN_POLL=1 "$SG" login work --host w1 >/dev/null 2>&1 & HP=$!
i=0; while [ ! -f "$H/tunnel.pid" ] || [ "$(alive "$(cat "$H/tunnel.pid")")" = gone ]; do sleep 0.2; i=$((i + 1)); [ "$i" -lt 50 ] || break; done
sleep 1
TP="$(cat "$H/tunnel.pid")"
kill -TERM "$HP"; wait "$HP" 2>/dev/null
sleep 2
assert_eq "$(alive "$TP")" "gone" "an interrupted login closes the tunnel"
assert_eq "$(w login-status "$(newest)" | jq -r .result.error)" "login-cancelled" "and cancels the sign-in there"
assert_eq "$(alive "$(cat "$R/claude-child.pid")")" "gone" "whose listener stops"

# --- off -------------------------------------------------------------------------------
o="$(HOME="$R" OVERCLAUDE_MAC_NAME=w1 "$SG" fleet agent off)"
assert_eq "$(printf '%s' "$o" | jq -c '[.takeAgent, .loginAgent]')" '[false,false]' "fleet agent off turns both off"
assert_eq "$(ls "$R/Library/LaunchAgents" | wc -l | tr -d ' ')" "0" "and removes both plists"

rm -rf "$H"
finish
