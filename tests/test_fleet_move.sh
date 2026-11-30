#!/bin/bash
# swap-guard fleet move / take: the menu bar app's Move and Undo. A fake cswap
# records switches; a stub ssh runs `fleet take` against a fake remote home.
. "$(dirname "$0")/lib.sh"
new_home

mkcswap() { # mkcswap <home> <active-number> — fake cswap with 3 accounts; switch rewrites the active one
  local h="$1"; mkdir -p "$h/.local/bin" "$h/.claude-swap-backup"
  printf '%s' "$2" > "$h/active"
  cat > "$h/.local/bin/cswap" <<'CS'
#!/bin/bash
a="$(cat "$HOME/active")"
acct() { printf '{"number":%s,"email":"%s","alias":"%s","active":%s,"usageStatus":"%s","loginExpiresAt":"2099-01-01T00:00:00Z"}' "$1" "$2" "$3" "$([ "$a" = "$1" ] && echo true || echo false)" "$4"; }
case "$1" in
  list) printf '{"activeAccountNumber":%s,"accounts":[%s,%s,%s]}\n' "$a" "$(acct 1 work@example.com work ok)" "$(acct 2 spare@example.com spare ok)" "$(acct 3 dead@example.com dead relogin_required)";;
  switch) echo "$2" >> "$HOME/switched"; echo "$2" > "$HOME/active"; echo '{"switched":true,"reason":"switched","warnings":[]}';;
esac
CS
  chmod +x "$h/.local/bin/cswap"
}
mkcswap "$HOME" 1
export PATH="$HOME/.local/bin:$PATH"
touch "$HOME/.claude-swap-backup/instant-swap.off"

# --- local move ------------------------------------------------------------------
o="$("$SG" fleet move testmac --to spare@example.com)"
assert_eq "$(printf '%s' "$o" | jq -c '{switched,from,to}')" '{"switched":true,"from":"work@example.com","to":"spare@example.com"}' "a click moves this Mac even with instant swap off"
assert_eq "$(cat "$HOME/switched")" "2" "cswap switch ran once, to slot 2"
assert_eq "$(jq -c 'if type=="array" then length else 0 end' "$HOME/.claude-swap-backup/ratelimit-capped.json" 2>/dev/null || echo 0)" "0" "the old account is not marked capped"
assert_eq "$(grep -c '"ev":"swap"' "$HOME/.claude-swap-backup/usage-history.jsonl")" "1" "one history row per move"
assert_contains "$(tail -n 1 "$HOME/.claude-swap-backup/usage-history.jsonl")" '"by":"panel"' "the row says the panel did it"
assert_eq "$(jq -r '[.from, .to, .source] | join(",")' "$HOME/.claude-swap-backup/ratelimit-last.json")" "1,2,panel" "the rate-limit hook is told, so a late limit error reuses this move"

# --- alias, already active, dead login, unknown ----------------------------------
o="$("$SG" fleet move local --to spare)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "already-active" "moving to the account it is on is a no-op"
o="$("$SG" fleet move testmac --to dead@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "relogin-required" "a dead login is refused"
o="$("$SG" fleet move testmac --to nobody@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "target-not-logged-in-here" "an unknown account is refused"
o="$("$SG" fleet move testmac --to 'x;rm')"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "bad-arguments" "unsafe account names are refused"
assert_eq "$(wc -l < "$HOME/switched" | tr -d ' ')" "1" "none of those switched"

# --- undo --------------------------------------------------------------------------
o="$("$SG" fleet move testmac --to work@example.com --expect work@example.com --by undo)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "not-on-that-account" "undo refuses when the Mac has moved on since"
o="$("$SG" fleet move testmac --to work@example.com --expect spare@example.com --by undo)"
assert_eq "$(printf '%s' "$o" | jq -r .switched)" "true" "undo moves it back"
assert_contains "$(tail -n 1 "$HOME/.claude-swap-backup/usage-history.jsonl")" '"by":"undo"' "the undo row says undo"
assert_contains "$(tail -n 1 "$HOME/.claude-swap-backup/auto.log")" '"source":"undo"' "auto.log records the undo"

# --- remote ------------------------------------------------------------------------
R="$HOME/hosts/w1"; mkcswap "$R" 1
mkdir -p "$HOME/.claude-swap-backup"; printf '{"hosts":[{"name":"w1"},{"name":"old"}]}' > "$HOME/.claude-swap-backup/fleet.json"
STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/ssh" <<STUBEOF
#!/bin/bash
while [ \$# -gt 0 ] && [ "\$1" != "--" ]; do shift; done; shift
h="\$1"; shift
case "\$h" in
  w1) HOME="$R" OVERCLAUDE_MAC_NAME=w1 PATH="$R/.local/bin:\$PATH" bash -c "\$*" ;;
  old) echo "usage: swap-guard fleet ..." >&2; exit 2;;
  *) exit 255;;
esac
STUBEOF
chmod +x "$STUB/ssh"
# the remote side runs the real swap-guard from this repo
ln -sf "$SG" "$R/.local/bin/swap-guard"
o="$(PATH="$STUB:$PATH" "$SG" fleet move w1 --to spare@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .switched)" "true" "a move on another Mac runs take there over SSH"
assert_eq "$(cat "$R/switched")" "2" "the remote cswap switched"
o="$(PATH="$STUB:$PATH" "$SG" fleet move old --to spare@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "kit-too-old" "an older kit there says so"
o="$(PATH="$STUB:$PATH" "$SG" fleet move ghost --to spare@example.com)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "not-in-fleet" "a Mac outside the fleet is refused"

finish
