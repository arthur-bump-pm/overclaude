#!/bin/bash
# fleet restart: another Mac restarted from here and followed until Claude works there.
# The other Mac is a fake: an ssh stub that runs the command here with fake system tools
# first on PATH. Nothing real is restarted, unlocked or asked for a password.
. "$(dirname "$0")/lib.sh"
new_home
B="$HOME/.claude-swap-backup"
echo '{"hosts":[{"name":"mini"},{"name":"hub"}]}' > "$B/fleet.json"
echo '{"macs":[{"name":"mini","busy":2}]}' > "$B/cache/fleet.json"
F="$HOME/fake"; mkdir -p "$F/bin" "$F/st" "$HOME/stub" "$HOME/Library/LaunchAgents" "$HOME/.local/bin"
export FAKE="$F/st" FAKE_BIN="$F/bin"
PW='p&a<s>"s\w  1'
export B1=11111111-AAAA-4AAA-8AAA-111111111111 B2=22222222-BBBB-4BBB-8BBB-222222222222

mk() { cat > "$1"; chmod +x "$1"; }
mk "$HOME/stub/ssh" <<'S'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE/argv"
[ "$1" = -G ] && { echo "hostname mini.example.ts.net"; exit 0; }
case " $* " in *" -v "*) v=1;; *) v=0;; esac
opts=(x); while [ "$1" != -- ]; do opts+=("$1"); shift; done
h="$2"; shift 2
[ "$h" = hub ] && { [ -f "$FAKE/hub-down" ] && exit 255; exit 0; }
[ -f "$FAKE/down" ] && exit 255
[ "$v" = 1 ] && { [ -f "$FAKE/no-key" ] || echo "debug1: Server host key: ssh-ed25519 $(cat "$FAKE/key")" >&2; }
# A pinned connection: refused, as ssh does, when the Mac there has another key.
for a in "${opts[@]}"; do case "$a" in UserKnownHostsFile=*) f="${a#*=}"; echo pinned >> "$FAKE/argv"; [ "$(cut -d " " -f 2,3 "$f")" = "$(cat "$FAKE/pub")" ] || exit 255;; esac; done
# A shell there that greets, once the Mac was told to restart and doesn't.
[ -f "$FAKE/greets" ] && [ -f "$FAKE/plist" ] && { echo "Welcome back"; exit 1; }
[ -f "$FAKE/swaps" ] && [ "$v" = 1 ] && [ "$(grep -c '^-v ' "$FAKE/argv")" -ge 2 ] && cut -d " " -f 1,2 "$FAKE/../hk2.pub" > "$FAKE/pub"
PATH="$FAKE_BIN:$PATH" SWAP_FAKE_REMOTE=1 bash -c "$*" | { if [ -t 0 ]; then cat; else sed "s|^hostpub	.*|hostpub	$(cat "$FAKE/pub")|"; fi; }; exit "${PIPESTATUS[0]}"
S
# sudo: -v signs in and is remembered (not with no-ticket), -k forgets, -l lists the rules.
mk "$F/bin/sudo" <<'S'
#!/bin/bash
printf 'sudo %s\n' "$*" >> "$FAKE/argv"
n=0; v=0; l=0; k=0
while :; do case "$1" in -k) k=1; shift;; -n) n=1; shift;; -S) shift;; -p) shift 2;; -v) v=1; shift;; -l) l=1; shift;; *) break;; esac; done
[ "$k" = 1 ] && rm -f "$FAKE/ticket"
[ $# -eq 0 ] && [ "$v$l" = 00 ] && exit 0
if [ ! -f "$FAKE/nopasswd" ] && [ ! -f "$FAKE/ticket" ]; then
  [ "$n" = 1 ] && { echo "sudo: a password is required" >&2; exit 1; }
  IFS= read -r p || { echo "sudo: no password was provided" >&2; exit 1; }
  [ "$p" = "$(cat "$FAKE/pw")" ] || { echo "Sorry, try again." >&2; exit 1; }
  [ -f "$FAKE/odd" ] && { echo "sudo: sorry, you must have a tty to run sudo" >&2; exit 1; }
  [ -f "$FAKE/no-admin" ] && { echo "Sorry, user x may not run sudo on mini." >&2; exit 1; }
fi
[ "$l" = 1 ] && { echo "Matching Defaults entries: env_reset$([ -f "$FAKE/logs" ] && echo ", log_input")$([ -f "$FAKE/logs-off" ] && echo ", !log_input")"; exit 0; }
[ "$v" = 1 ] && { [ "$k" = 1 ] || [ -f "$FAKE/no-ticket" ] || touch "$FAKE/ticket"; exit 0; }
exec "$@"
S
mk "$F/bin/fdesetup" <<'S'
#!/bin/bash
case "$1" in
  status) echo "FileVault is $(cat "$FAKE/fv")."; exit 0;;
  supportsauthrestart) cat "$FAKE/ar"; exit 0;;
  authrestart)
    cat > "$FAKE/plist"
    [ -f "$FAKE/refuse" ] && { echo "Error: refused $(cat "$FAKE/pw")" >&2; exit 11; }
    [ -f "$FAKE/hang" ] || { echo $B2 > "$FAKE/boot"; echo root > "$FAKE/console"; }
    [ -f "$FAKE/dies" ] && touch "$FAKE/down"
    exit 255;;
esac
S
mk "$F/bin/shutdown" <<'S'
#!/bin/bash
echo "shutdown $*" >> "$FAKE/argv"; echo $B2 > "$FAKE/boot"
S
mk "$F/bin/sysctl" <<'S'
#!/bin/bash
cat "$FAKE/boot"
S
mk "$F/bin/stat" <<'S'
#!/bin/bash
cat "$FAKE/console"
[ -f "$FAKE/logs-in" ] && [ "$(cat "$FAKE/boot")" = $B2 ] && id -un > "$FAKE/console"
exit 0
S
mk "$F/bin/security" <<'S'
#!/bin/bash
echo "security $*" >> "$FAKE/argv"
case "$1" in
  unlock-keychain) cat > "$FAKE/security-in"; [ -f "$FAKE/kc-stuck" ] || touch "$FAKE/kc-open";;
  show-keychain-info) [ -f "$FAKE/kc-open" ] || exit 36;;
esac
S
mk "$F/bin/pgrep" <<'S'
#!/bin/bash
case "$2" in t3) exit 0;; limactl) [ "$(cat "$FAKE/boot")" = $B1 ];; *) exit 1;; esac
S
mk "$F/bin/launchctl" <<'S'
#!/bin/bash
exit 0
S
printf '#!/bin/bash\necho Darwin\n' | mk "$F/bin/uname"
printf '#!/bin/bash\necho 26.3.1\n' | mk "$F/bin/sw_vers"
printf '#!/bin/bash\necho mini-local\n' | mk "$F/bin/scutil"
printf '#!/bin/bash\necho "Now drawing from '"'AC Power'"'"\n' | mk "$F/bin/pmset"
printf '#!/bin/bash\necho com.example.job\n' | mk "$F/bin/plutil"
printf '#!/bin/bash\n[ -f "$FAKE/kc-open" ] && echo "{ \\"loggedIn\\": true }" || echo "{ \\"loggedIn\\": false }"\n' | mk "$HOME/.local/bin/claude"
touch "$HOME/Library/LaunchAgents/com.example.job.plist"
export PATH="$HOME/stub:$PATH" SWAP_RESTART_WAIT=2 SWAP_RESTART_EVERY=1 SWAP_RESTART_LOGIN_WAIT=4 SWAP_RESTART_SETTLE=0

# Two throwaway host keys: the Mac's, and another one's.
for k in 1 2; do ssh-keygen -q -t ed25519 -N '' -f "$F/hk$k"; done
fp() { ssh-keygen -lf "$F/hk$1.pub" | awk '{print $2}'; }
reset() { rm -rf "$FAKE"; mkdir -p "$FAKE"; echo $B1 > "$FAKE/boot"; id -un > "$FAKE/console"; echo On > "$FAKE/fv"; fp 1 > "$FAKE/key"; cut -d " " -f 1,2 "$F/hk1.pub" > "$FAKE/pub"; echo true > "$FAKE/ar"; printf '%s\n' "$PW" > "$FAKE/pw"; }
ok() { "$SG" fleet restart mini --check | jq -r .approval; }
run() { local a; a="$(ok)"; [ -z "${AFTER:-}" ] || eval "$AFTER"; printf '%s\n' "${1:-$PW}" | "$SG" fleet restart mini --yes --approved "$a" --json --password-stdin 2>&1; }
st() { printf '%s\n' "$1" | jq -r --arg s "$2" 'select(.step == $s) | .state' | tail -n 1; }
er() { printf '%s\n' "$1" | jq -r 'select(.error) | .error' | tail -n 1; }

# --- --check: reads only ---------------------------------------------------------------
reset
c="$("$SG" fleet restart mini --check)"
assert_eq "$(printf '%s' "$c" | jq -c '[.ok,.filevault,.busy,.backup,.before]')" '[true,true,2,"hub",{"t3":true,"docker":true,"jobs":1}]' "check: what will stop, the way back in, what runs now"
assert_eq "$(grep -cE 'sudo|authrestart -input|unlock-keychain' "$FAKE/argv")" "0" "check never uses sudo, restarts or unlocks"
assert_eq "$("$SG" fleet restart nosuch --check | jq -r .error)" "unknown-mac" "a Mac that isn't in the fleet is refused"
echo false > "$FAKE/ar"
assert_eq "$("$SG" fleet restart mini --check | jq -r .error)" "no-authrestart" "FileVault on without authrestart: refused, it would stay locked"
echo weird > "$FAKE/fv"
assert_eq "$("$SG" fleet restart mini --check | jq -r .error)" "filevault-unknown" "FileVault unreadable: refused"
reset; touch "$FAKE/down"
assert_eq "$("$SG" fleet restart mini --check | jq -r .error)" "no-answer" "a Mac that doesn't answer"

# --- the whole way -----------------------------------------------------------------------
reset; touch "$FAKE/logs-in"
o="$(run)"; rc=$?
assert_eq "$rc" "0" "a full restart ends well"
assert_eq "$(printf '%s\n' "$o" | jq -r 'select(.state != "running") | .step + ":" + .state' | paste -sd' ' -)" \
  "check:done password:done restart:done wait:done claude:done login:needs-user login:done summary:done" "every step, in order"
assert_eq "$(printf '%s\n' "$o" | jq -r 'select(.open) | .open')" "vnc://$(id -un)@mini.example.ts.net" "the login step names the Screen Sharing address"
assert_eq "$(printf '%s\n' "$o" | jq -c 'select(.step == "summary") | [.back,.missing]')" '[["Claude login","T3","Scheduled jobs (1 of 1)"],["Docker"]]' "what is back, and what isn't"
assert_eq "$(plutil -extract Password raw "$FAKE/plist" 2>/dev/null)" "$PW" "the plist carries the password exactly, odd characters too"
assert_eq "$(cat "$FAKE/security-in")" "$PW" "the keychain gets the same password"
assert_eq "$(grep -cF "$PW" "$FAKE/argv")" "0" "the password is never an argument"
assert_eq "$(printf '%s' "$o" | grep -cF 's>')" "0" "nor in the output"
assert_eq "$(printf '%s\n' "$PW" | bash -x "$SG" fleet restart mini --yes --approved x --json --password-stdin 2>&1 | grep -cF 's>')" "0" "nor in a trace of the script"
assert_eq "$(grep -rlF "$PW" "$B" 2>/dev/null | wc -l | tr -d ' ')" "0" "nor in any of our files"

# --- the same without a password for sudo: it doesn't end up in front of the plist ------
reset; touch "$FAKE/nopasswd" "$FAKE/logs-in"; run >/dev/null
assert_eq "$(head -n 1 "$FAKE/plist" | cut -c1-5)" "<?xml" "sudo without a password: the plist still starts clean"
reset; touch "$FAKE/nopasswd" "$FAKE/logs-in"; o="$(run not-checked)"
assert_eq "$(printf '%s\n' "$o" | jq -r 'select(.step == "password" and .state == "done") | .verified')" "false" "and a password sudo never looked at isn't called right"
reset; touch "$FAKE/no-ticket"; o="$(run)"
assert_eq "$(er "$o"),$([ -f "$FAKE/plist" ] && echo sent || echo none)" "restart-refused,none" "sudo that forgets at once: refused, and no password lands in the command"
reset; touch "$FAKE/odd"; o="$(run)"
assert_eq "$(er "$o")" "password-check-failed" "sudo failing for another reason isn't called a wrong password"
reset; touch "$FAKE/logs-off" "$FAKE/logs-in"; o="$(run)"
assert_eq "$(st "$o" summary)" "done" "input logging that is switched off doesn't stop a restart"

# --- FileVault off: a plain restart ------------------------------------------------------
reset; echo Off > "$FAKE/fv"; o="$(run)"
assert_eq "$(grep -c '^shutdown -r now' "$FAKE/argv")" "1" "FileVault off: shutdown -r"
assert_eq "$([ -f "$FAKE/plist" ] && echo yes || echo no)" "no" "and no FileVault login is sent"

# --- failures ------------------------------------------------------------------------------
reset; o="$(run wrong)"
assert_eq "$(st "$o" password),$(er "$o"),$(cat "$FAKE/boot")" "failed,wrong-password,$B1" "a wrong password: nothing restarted"
reset; touch "$FAKE/no-admin"; o="$(run)"
assert_eq "$(er "$o"),$(cat "$FAKE/boot")" "no-admin,$B1" "no admin rights: nothing restarted"
reset; touch "$FAKE/refuse"; o="$(run)"
assert_eq "$(er "$o")" "restart-refused" "a refused restart says so"
assert_eq "$(printf '%s' "$o" | grep -cF 's>')" "0" "an error text with the password in it is hidden"
reset; touch "$FAKE/logs"; o="$(run)"
assert_eq "$(er "$o"),$(cat "$FAKE/boot")" "sudo-logs-input,$B1" "sudo that logs what is typed: no password in its log, nothing restarted"
reset; touch "$FAKE/hang" "$FAKE/greets"; o="$(run)"
assert_eq "$(st "$o" wait)" "failed" "a greeting instead of a start id is no restart"
reset; touch "$FAKE/hang"; o="$(run)"
assert_eq "$(st "$o" wait),$(er "$o")" "failed,not-restarted" "still answering on the old start: not called a restart"
reset; touch "$FAKE/dies"; o="$(run)"
assert_eq "$(er "$o")" "not-back" "never answers again"
assert_contains "$o" "On hub (same network), run: ssh $(id -un)@mini-local.local" "with the way in through the other Mac"
reset; touch "$FAKE/kc-stuck"; o="$(run)"
assert_eq "$(st "$o" claude),$(printf '%s\n' "$o" | jq -r 'select(.error == "keychain-locked") | .copy' | cut -c1-24)" "needs-user,security unlock-keychain" "a locked keychain: unlock it, no new login"
assert_eq "$(st "$o" login),$(st "$o" summary)" "skipped,done" "nobody logs in on the screen: said, and still summed up"

# --- the yes holds only for what was shown ---------------------------------------------------
reset; o="$(AFTER='fp 2 > "$FAKE/key"; cut -d " " -f 1,2 "$F/hk2.pub" > "$FAKE/pub"' run)"
assert_eq "$(er "$o"),$(cat "$FAKE/boot"),$(grep -c '^sudo' "$FAKE/argv")" "changed,$B1,0" "the name leads to another Mac now: no password sent, nothing restarted"
reset; o="$(AFTER='"$SG" fleet restart-ask mini "Wait for the team" >/dev/null' run)"
assert_eq "$(er "$o"),$(cat "$FAKE/boot")" "changed,$B1" "something new to confirm first: asked again"
"$SG" fleet restart-ask mini off >/dev/null
reset; touch "$FAKE/no-key"
assert_eq "$("$SG" fleet restart mini --check | jq -r .error)" "no-host-key" "a Mac that can't be told apart gets no password"
reset; printf '#!/bin/bash\necho '"'"'x;rm -rf y'"'"'\n' > "$F/bin/scutil"
assert_eq "$("$SG" fleet restart mini --check | jq -r .localName)" "" "an odd name never goes into a command to copy"
printf '#!/bin/bash\necho mini-local\n' > "$F/bin/scutil"

reset; touch "$FAKE/swaps"; o="$(run)"
assert_eq "$(cat "$FAKE/boot"),$(st "$o" password)" "$B1,failed" "the name leads elsewhere right after the check: the pinned key keeps the password here"
reset; sysctl -n kern.bootsessionuuid > "$FAKE/boot"
assert_eq "$("$SG" fleet restart mini --check | jq -r .error)" "this-mac" "a name that leads back to this Mac"

# --- never without a yes --------------------------------------------------------------------
reset; o="$(printf '%s\n' "$PW" | "$SG" fleet restart mini --json --password-stdin)"
assert_eq "$(er "$o"),$(cat "$FAKE/boot")" "not-confirmed,$B1" "a password without --yes restarts nothing"
o="$("$SG" fleet restart mini --yes --json < /dev/null)"
assert_eq "$(er "$o"),$(cat "$FAKE/boot")" "no-password,$B1" "no terminal and no password: nothing"

# --- restart-ask ------------------------------------------------------------------------------
"$SG" fleet restart-ask mini "The team is ready" >/dev/null
assert_eq "$("$SG" fleet restart mini --check | jq -r .ask)" "The team is ready" "what to confirm first comes with the check"
"$SG" fleet add mini >/dev/null 2>&1
"$SG" fleet restart-ask mini off >/dev/null
assert_eq "$(jq -c '[.hosts[] | has("restartAsk")] | any' "$B/fleet.json")" "false" "and can be taken away"
rm -rf "$HOME"
finish
