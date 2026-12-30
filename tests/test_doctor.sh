#!/bin/bash
# doctor.sh account classification: unaliased accounts, dead vs transient tokens.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/cswap" <<'EOF'
#!/bin/bash
case "$1" in
  --version) echo "claude-swap 0.26.0" ;;
  list) echo '{"activeAccountNumber":1,"accounts":[
    {"number":1,"alias":"work","email":"work@example.com","active":true,"usageStatus":"token_expired"},
    {"number":2,"email":"personal@example.com","active":false,"usageStatus":"relogin_required"}]}' ;;
esac
EOF
chmod +x "$STUB/cswap"
export PATH="$STUB:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1
out="$(bash "$REPO/doctor.sh" 2>&1)"
assert_contains "$out" "[warn] account 2 (personal): token dead (relogin_required)" "an account without an alias still shows its dead token"
assert_contains "$out" "swap-guard login 2" "with the safe re-login as the fix"
assert_contains "$out" "[ok]   account 1 (work): token_expired" "token_expired is transient, not dead"
assert_contains "$out" "no global CLAUDE.md" "doctor handles a missing CLAUDE.md"
printf '%s\n' '@NOTES.md' '@~/.claude/RULES.md' '@gone.md' hello > "$HOME/.claude/CLAUDE.md"
head -c 30000 /dev/zero | tr '\0' 'x' > "$HOME/.claude/NOTES.md"
head -c 20000 /dev/zero | tr '\0' 'y' > "$HOME/.claude/RULES.md"
out="$(bash "$REPO/doctor.sh" 2>&1)"
assert_contains "$out" "[warn] global instructions are 48 KB" "imports count toward the instruction size (relative and ~/ paths)"
assert_contains "$out" "imports files that don't exist: gone.md" "a missing @import is flagged"
rm -f "$HOME/.claude/RULES.md"
out="$(bash "$REPO/doctor.sh" 2>&1)"
assert_contains "$out" "[ok]   global instructions 29 KB" "under the budget → ok"
pre="$("$SG" preflight 1)"
assert_eq "$(printf '%s' "$pre" | jq -r .verdict)" "ok" "preflight agrees: token_expired is not relogin-required"
# Fleet: a Mac with a dead login AND an older kit gets both warnings (the dead login used to hide the version).
B="$HOME/.claude-swap-backup"; mkdir -p "$B/cache"
echo "1.15.0" > "$B/kit-version"
echo '{"hosts":[{"name":"hub"},{"name":"mini"},{"name":"fine"}]}' > "$B/fleet.json"
echo '{"macs":[{"name":"me","self":true,"online":true,"kit":"1.15.0"},
  {"name":"hub","online":true,"kit":"1.14.2","dead":["personal@example.com"]},
  {"name":"mini","online":true,"kit":"1.14.2"},
  {"name":"fine","online":true,"kit":"1.15.0"}]}' > "$B/cache/fleet.json"
out="$(bash "$REPO/doctor.sh" 2>&1)"
assert_contains "$out" "[warn] hub: dead login(s): personal@example.com" "a worker's dead login is flagged"
assert_contains "$out" "[warn] hub: overclaude 1.14.2 (this Mac: 1.15.0)" "and its older kit too, not hidden by the dead login"
assert_contains "$out" "[warn] mini: overclaude 1.14.2 (this Mac: 1.15.0)" "an older kit alone is flagged"
assert_contains "$out" "[ok]   fine: online, overclaude 1.15.0" "a current Mac with live logins is ok"
assert_absent "$out" "[ok]   hub:" "a Mac with warnings gets no ok line"
# --- a locked keychain is not a dead login ---------------------------------------------
cat > "$STUB/cswap" <<'EOF'
#!/bin/bash
case "$1" in
  --version) echo "claude-swap 0.26.0" ;;
  list) echo '{"activeAccountNumber":1,"accounts":[
    {"number":1,"alias":"work","email":"work@example.com","active":true,"usageStatus":"no_credentials"},
    {"number":2,"email":"personal@example.com","active":false,"usageStatus":"keychain_unavailable"},
    {"number":3,"alias":"gone","email":"gone@example.com","active":false,"usageStatus":"no_credentials"}]}' ;;
esac
EOF
out="$(SSH_CONNECTION='' bash "$REPO/doctor.sh" 2>&1)"
assert_contains "$out" "the macOS keychain is locked, so Claude looks logged out here" "a locked keychain is named"
assert_contains "$out" "security unlock-keychain" "with the unlock as the fix"
assert_absent "$out" "account in use): token dead" "and the one in use is not called dead"
assert_contains "$out" "account 3 (gone): token dead" "an account whose login really is missing still is"
assert_absent "$out" "swap-guard login 2 " "nor is a new login offered"
out="$(SSH_CONNECTION='1 2 3 4' bash "$REPO/doctor.sh" 2>&1)"
assert_contains "$out" "normal over SSH" "over SSH it says that this is normal"
rm -rf "$HOME"
finish
