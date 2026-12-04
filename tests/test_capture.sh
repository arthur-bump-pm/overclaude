#!/bin/bash
# After a /login in Claude Code on the active account, the memory tick saves the new
# login into cswap (the manual "then: cswap add"): only for the same account (email and
# organization), only when the live login is newer than cswap's readable copy, once it
# has been seen on two ticks in a row, once per login, never as a probe.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1   # 1=work (active), 2=personal

STUB="$HOME/stubbin"; KC="$HOME/kc"; mkdir -p "$STUB" "$KC"
cat > "$STUB/security" <<'S'
#!/bin/bash
a=""; s=""
while [ $# -gt 0 ]; do case "$1" in -a) a="$2"; shift;; -s) s="$2"; shift;; esac; shift; done
f="$HOME/kc/$s/$a"; [ -f "$f" ] || exit 44
cat "$f"
S
cat > "$STUB/cswap" <<'S'
#!/bin/bash
echo "$*" >> "$HOME/cswap-calls"
case "$*" in
  add) [ -f "$HOME/cswap-cancel" ] && { echo "Overwrite slot 1? [y/N] Cancelled"; exit 0; }
       [ -f "$HOME/cswap-unverified" ] && { echo "Warning: could not verify the token's account. Registering anyway"; exit 0; }
       cp "$HOME/kc/Claude Code-credentials/tester" "$HOME/kc/claude-swap/account-1-work@example.com"; echo "Added";;
  "list --json") echo '{"accounts":[]}';;
esac
S
printf '#!/bin/bash\necho "$*" >> "$HOME/notified"\n' > "$STUB/osascript"
chmod +x "$STUB"/*
export PATH="$STUB:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1 USER=tester SWAP_NO_USAGE_HISTORY=1
unset CLAUDE_CONFIG_DIR
B="$HOME/.claude-swap-backup"
touch "$B/mem-autoclean.off"; export SWAP_MEM_TEST_ONLY="ocmem-nomatch-$$-$RANDOM"
NOW="$(date +%s)"
item() { # item <svc> <acct> <login-ends-in-seconds>
  mkdir -p "$KC/$1"
  printf '{"claudeAiOauth":{"accessToken":"x","refreshToken":"y","expiresAt":%s,"refreshTokenExpiresAt":%s}}' \
    "$(( (NOW + 28800) * 1000 ))" "$(( (NOW + $3) * 1000 ))" > "$KC/$1/$2"
}
live_as() { printf '{"oauthAccount":{"emailAddress":"%s","organizationUuid":"%s"}}' "$1" "${2:-org-1}" > "$HOME/.claude.json"; }
jq '.accounts["1"].organizationUuid = "org-1"' "$B/sequence.json" > "$B/s.tmp" && mv "$B/s.tmp" "$B/sequence.json"
adds() { grep -c '^add$' "$HOME/cswap-calls" 2>/dev/null || echo 0; }
tick() { "$SG" mem tick "$@" >/dev/null; }

# Same login in both: nothing to do.
live_as work@example.com
item "Claude Code-credentials" tester $(( 20 * 86400 ))
item claude-swap account-1-work@example.com $(( 20 * 86400 ))
tick
assert_eq "$(adds)" "0" "the live login is cswap's copy: no cswap add"

# /login with the same account: a new login (later end date) is saved once.
item "Claude Code-credentials" tester $(( 30 * 86400 ))
rm -f "$HOME/notified"; tick --no-notify
assert_eq "$(adds)" "0" "first sight of a new login: not yet (it may be mid-write)"
tick --no-notify
assert_eq "$(adds)" "1" "seen again a minute later: the newer live login of the active account is saved (cswap add)"
assert_eq "$(tail -n 1 "$B/capture.log" | jq -r '[.action, .slot, .saved] | map(tostring) | join(",")')" "capture,1,true" "and logged"
assert_absent "$(cat "$HOME/notified" 2>/dev/null)" "cswap" "--no-notify posts nothing about it (the memory watch may post its own)"
tick
assert_eq "$(adds)" "1" "once saved, it is not saved again"

# Notified when on.
item "Claude Code-credentials" tester $(( 31 * 86400 ))
tick; tick
assert_contains "$(cat "$HOME/notified")" "Saved your new work login into cswap" "a notification says it was saved"

# A probe never acts; neither does SWAP_NO_CAPTURE or a custom config dir.
item "Claude Code-credentials" tester $(( 32 * 86400 ))
tick --probe; tick --probe; SWAP_NO_CAPTURE=1 tick; SWAP_NO_CAPTURE=1 tick; CLAUDE_CONFIG_DIR="$HOME/other" tick; CLAUDE_CONFIG_DIR="$HOME/other" tick
assert_eq "$(adds)" "2" "probe, SWAP_NO_CAPTURE and CLAUDE_CONFIG_DIR leave it alone"

# A token refresh never moves the end date: no save.
item claude-swap account-1-work@example.com $(( 33 * 86400 ))
item "Claude Code-credentials" tester $(( 33 * 86400 ))
tick; tick
assert_eq "$(adds)" "2" "same end date (a refresh, or a switch that copied it in): no save"

# Logged in as another account: left to the user.
item "Claude Code-credentials" tester $(( 40 * 86400 ))
live_as personal@example.com
tick; tick
assert_eq "$(adds)" "2" "a login with another account than the active slot is never saved automatically"
live_as work@example.com org-2
tick; tick
assert_eq "$(adds)" "2" "nor the same email in another organization (cswap keys slots on both)"
live_as WORK@example.com
tick; tick
assert_eq "$(adds)" "3" "the email is matched without regard to case"
item "Claude Code-credentials" tester $(( 41 * 86400 ))

# cswap asks y/N (no terminal → Cancelled): tried once, the user is told.
touch "$HOME/cswap-cancel"; rm -f "$HOME/notified"
tick; tick; tick; tick
assert_eq "$(adds)" "4" "a cancelled save is tried once per login, not every minute"
assert_eq "$(tail -n 1 "$B/capture.log" | jq -r .saved)" "false" "logged as not saved"
assert_contains "$(cat "$HOME/notified")" "could not be saved into cswap for sure. In a terminal: cswap add" "and the user is told what to run"
rm -f "$HOME/cswap-cancel"

# cswap could not ask whose token it is ("Registering anyway"): not reported as saved.
touch "$HOME/cswap-unverified"; item "Claude Code-credentials" tester $(( 42 * 86400 ))
tick; tick
assert_eq "$(adds),$(tail -n 1 "$B/capture.log" | jq -r .saved)" "5,false" "an unverified save counts as not saved"
rm -f "$HOME/cswap-unverified"

# cswap's copy unreadable (locked, missing): an unread copy is not an old one.
rm -f "$KC/claude-swap/account-1-work@example.com"; item "Claude Code-credentials" tester $(( 43 * 86400 ))
tick; tick
assert_eq "$(adds)" "5" "no readable saved copy: no save"

# A locked keychain (no live item read): nothing.
item claude-swap account-1-work@example.com $(( 9 * 86400 )); rm -rf "$KC/Claude Code-credentials"
tick; tick
assert_eq "$(adds)" "5" "no live item read: no save"

rm -rf "$HOME"
finish
