#!/bin/bash
# UX fixes in install.sh, doctor.sh and uninstall.sh:
#   Top-15 #3/U6  install ends with next steps, and says when it had warnings;
#   U2            no raw "epoch:" line;
#   B2            a healthy doctor says "healthy." (never "— 0 warning(s)");
#   B11           doctor checks every hook the fragment registers (burn-guard too), and
#                 a CRLF / indented @ULTRACODE.md line is flagged and cleaned up;
#   B3            a dead login on the ACTIVE account gets the /login fix, not
#                 swap-guard login N, and doctor --fix never offers that re-login;
#   B14           memory watcher off is info and says what else stops;
#   B12           uninstall names Huddle, cswap's account list and the packages.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"
new_home
VEND_VER=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$REPO/vendor/claude-swap/pyproject.toml" | head -1)
STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/cswap" <<EOS
#!/bin/bash
case "\$1" in
  --version) echo "claude-swap $VEND_VER" ;;
  list) if [ -s "\$HOME/list.json" ]; then cat "\$HOME/list.json"; else echo '{"accounts":[]}'; fi ;;
esac
exit 0
EOS
# launchctl: every call succeeds and touches nothing (the real launchd is keyed by uid).
printf '#!/bin/bash\nexit 0\n' > "$STUB/launchctl"
printf '#!/bin/bash\n[ "$1" = --version ] && echo "2.1.300 (Claude Code)"\nexit 0\n' > "$STUB/claude"
chmod +x "$STUB/cswap" "$STUB/launchctl" "$STUB/claude"
export PATH="$STUB:$HOME/.local/bin:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1
B="$HOME/.claude-swap-backup"

# install, no accounts yet
out="$(bash "$REPO/install.sh" 2>&1)"
assert_contains "$out" "1) cswap add" "install with no accounts: next step is cswap add"
assert_contains "$out" "cswap alias 1 work" "then a short name"
assert_contains "$out" "open a NEW Claude Code session" "then a new session"
assert_absent "$out" "epoch:" "no raw epoch line"
assert_contains "$out" "Done." "no warnings: Done."

# install with an account, and a warning (~/.local/bin off PATH)
cat > "$B/sequence.json" <<'J'
{"activeAccountNumber": 1, "sequence": [1, 2],
 "accounts": {"1": {"email": "work@example.com", "alias": "work"}, "2": {"email": "personal@example.com", "alias": "personal"}}}
J
out="$(PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin" bash "$REPO/install.sh" 2>&1)"
assert_contains "$out" "restart open Claude Code sessions" "install with accounts: restart open sessions"
assert_absent "$out" "1) cswap add" "and no first-account steps"
assert_contains "$out" "warning(s) — run: overclaude doctor" "warnings: says so instead of Done."
assert_absent "$out" "Done." "and not Done."

# doctor: healthy
cat > "$HOME/list.json" <<'J'
{"activeAccountNumber":1,"accounts":[{"number":1,"alias":"work","email":"work@example.com","active":true,"usageStatus":"ok"},
 {"number":2,"alias":"personal","email":"personal@example.com","active":false,"usageStatus":"ok"}]}
J
doc() { bash "$REPO/doctor.sh" "$@" 2>&1; }
out="$(doc)"
assert_contains "$out" "doctor: healthy." "control: a fresh install is healthy"
assert_absent "$out" "0 warning(s)" "B2: no '— 0 warning(s)'"
assert_contains "$out" "PostToolUse hook → swap-guard burn-guard --hook" "B11: the burn-guard hook is checked"

# B11: a dropped burn-guard hook fails
S="$HOME/.claude/settings.json"; cp "$S" "$HOME/settings.keep"
jq '.hooks.PostToolUse |= map(select(any(.hooks[]; .command | contains("burn-guard")) | not))' "$HOME/settings.keep" > "$S"
assert_contains "$(doc)" "PostToolUse hook for swap-guard burn-guard --hook is not registered" "B11: a missing burn-guard hook is flagged"
cp "$HOME/settings.keep" "$S"

# B11: CRLF / indented ULTRACODE import
printf '%s\r\n' 'my rules' '  @ULTRACODE.md ' '@ULTRACODE.mdx' > "$HOME/.claude/CLAUDE.md"
assert_contains "$(doc)" "still imports @ULTRACODE.md" "B11: a CRLF, indented @ULTRACODE.md line is flagged"

# B3: the active account's login is dead
cat > "$HOME/list.json" <<'J'
{"activeAccountNumber":1,"accounts":[{"number":1,"alias":"work","email":"work@example.com","active":true,"usageStatus":"relogin_required"},
 {"number":2,"alias":"personal","email":"personal@example.com","active":false,"usageStatus":"relogin_required"}]}
J
rm -f "$HOME/.claude/CLAUDE.md"
out="$(doc --fix < /dev/null)"
l1="$(printf '%s\n' "$out" | grep -A1 'account 1 (work' | head -n 2)"
assert_contains "$l1" "run /login and sign in as the same account" "B3: the active account is renewed inside Claude Code"
assert_absent "$l1" "swap-guard login 1" "B3: never swap-guard login for the active account"
assert_contains "$out" "swap-guard login 2" "control: an inactive dead account still gets swap-guard login"
assert_absent "$out" "account 1: run in a terminal" "B3: doctor --fix does not offer the refused re-login"

# B14: memory watcher off is info, and says what else stops
echo '{"accounts":[]}' > "$HOME/list.json"
"$HOME/.local/bin/swap-guard" mem watch off > "$HOME/mw.json"
assert_contains "$(jq -r .note "$HOME/mw.json")" "saving a /login into cswap" "B14: mem watch off says what else stops"
out="$(doc)"
assert_contains "$out" "[info] memory watcher is off" "B14: doctor shows it as info"
assert_contains "$out" "saving a /login into cswap by itself" "B14: with what else stops"
assert_absent "$out" "[ok]   memory watcher is off" "B14: not a plain ok"
# With the watcher off, a /login of the account in use is not saved by itself: cswap add is a step.
cat > "$HOME/list.json" <<'J'
{"activeAccountNumber":1,"accounts":[{"number":1,"alias":"work","email":"work@example.com","active":true,"usageStatus":"relogin_required"}]}
J
assert_contains "$(doc | grep -A1 'account 1 (work')" "then run: cswap add" "B3/B14: watcher off: the /login fix includes cswap add"
echo '{"accounts":[]}' > "$HOME/list.json"

# B12 + B11: uninstall
mkdir -p "$HOME/Applications/Huddle.app"
printf '%s\r\n' 'my rules' "$(printf '\t')@ULTRACODE.md" > "$HOME/.claude/CLAUDE.md"
out="$(bash "$REPO/uninstall.sh" 2>&1)"
assert_contains "$out" "Huddle (the menu bar app) is still installed" "B12: uninstall says Huddle is still there"
assert_contains "$out" "Login Items" "B12: and how to remove it"
assert_contains "$out" "cswap's account list" "B12: the state dir holds cswap's accounts"
assert_contains "$out" "pipx uninstall overclaude" "B12: the packages are named"
assert_eq "$(cat "$HOME/.claude/CLAUDE.md")" "my rules"$'\r' "B11: uninstall removes a CRLF, tab-indented @ULTRACODE.md line and keeps the rest"
rm -rf "$HOME"
finish
