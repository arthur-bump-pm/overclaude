#!/bin/bash
# swap-guard UX fixes:
#   B7/Top-15 #8  help on stdout (exit 0) with the missing lines; an unknown command is one
#                 short line on stderr (exit 2), not 70 lines of usage;
#   Top-15 #14    auto on|off = auto install|uninstall;
#   B8            logins --text / forecast --text print a sentence on error, never JSON;
#   B13           login rejects an unknown option;
#   U50           fleet move with bad arguments carries a usage line;
#   U52           "every account is at its limit" names the first reset;
#   Top-15 #12    the instant swap's no-room notification names who needs a login;
#   B3            the keepalive's dead-login notice for the ACTIVE account gives the /login fix;
#   Top-15 #13    the burn guard offers /handoff instead of writing one.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
STUB="$HOME/stubbin"; mkdir -p "$STUB"
# Nothing here may reach the real launchd, a real notification, a real cswap or claude.
printf '#!/bin/bash\necho "$*" >> "$HOME/launchctl-calls"\nexit 0\n' > "$STUB/launchctl"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "$HOME/notes"\nexit 0\n' > "$STUB/osascript"
printf '#!/bin/bash\nexit 1\n' > "$STUB/claude"
cat > "$STUB/cswap" <<'EOS'
#!/bin/bash
case "$*" in
  "list --json"*) printf '%s\n' "${STUB_LIST:-{\"accounts\":[]\}}" ;;
  *--dry-run*)    printf '%s\n' "$STUB_DRY"; exit "${STUB_DRY_RC:-0}" ;;
  *) exit 9 ;;
esac
EOS
chmod +x "$STUB"/*
export PATH="$STUB:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1

# B7
out="$("$SG" help 2>/dev/null)"; rc=$?
assert_eq "$rc" 0 "help exits 0"
for w in "dash" "insights" "fleet move <mac|local> --to <account>" "fleet agent on|off|status" "auto on [opts] | auto off"; do
  assert_contains "$out" "$w" "help lists: $w"
done
assert_absent "$out" "route-guard" "route-guard stays hidden"
assert_absent "$out" "usage-refresh" "usage-refresh stays hidden"
assert_eq "$("$SG" --help 2>/dev/null | head -n 1)" "$(printf '%s\n' "$out" | head -n 1)" "--help prints the same on stdout"
"$SG" -h >/dev/null 2>&1; assert_eq "$?" 0 "-h exits 0"
err="$("$SG" frobnicate 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 2 "an unknown command exits 2"
assert_contains "$err" "swap-guard: unknown command: frobnicate" "and says which word it did not know"
assert_contains "$err" "swap-guard help" "and where the list is"
assert_le "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" 3 "in a few lines, not the whole usage"

# Top-15 #14
o="$("$SG" auto off)"
assert_eq "$(printf '%s' "$o" | jq -r 'has("uninstalled")')" "true" "auto off = auto uninstall"
o="$(STUB_DRY='{"event":"no-switch","reason":"below-threshold"}' STUB_DRY_RC=2 "$SG" auto on --threshold 90 2>&1)"
assert_eq "$(printf '%s' "$o" | jq -r '.generated // .installed' 2>/dev/null)" "true" "auto on = auto install"
assert_contains "$(cat "$HOME/Library/LaunchAgents/com.overclaude.autoswap.plist" 2>/dev/null)" "<string>90</string>" "with its options"
"$SG" auto off >/dev/null

# B8
for c in logins forecast; do
  o="$("$SG" $c --text 2>&1)"
  assert_absent "$o" "{" "$c --text with no accounts: no JSON"
  assert_contains "$o" "No accounts yet: run cswap add" "$c --text with no accounts: what to do"
done
write_seq 1
assert_contains "$("$SG" forecast --text 2>&1)" "No usage data yet: run cswap list" "forecast --text without usage data: what to do"
assert_eq "$("$SG" forecast | jq -r .error)" "no-data" "control: the JSON form is unchanged"
rm -f "$HOME/.claude-swap-backup/sequence.json"

# B13
err="$("$SG" login work --profle Personal 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 2 "login with an unknown option exits 2"
assert_contains "$err" "unknown option: --profle" "and names it"

# U50
o="$("$SG" fleet move 2>/dev/null)"
assert_eq "$(printf '%s' "$o" | jq -r .reason)" "bad-arguments" "control: fleet move with no arguments is refused"
assert_contains "$(printf '%s' "$o" | jq -r '.detail // ""')" "usage: swap-guard fleet move <mac|local> --to <account>" "with a usage line"

# U52
write_seq 2
B="$HOME/.claude-swap-backup"; NOW="$(date +%s)"
cat > "$B/cache/usage.json" <<JSON
{"accounts":{"1":{"fetchedAt":$NOW,"lastGood":{"five_hour":{"pct":100,"resets_at":"$(iso_in 7200)"},"seven_day":{"pct":60,"resets_at":"$(iso_in 90000)"}}},
             "2":{"fetchedAt":$NOW,"lastGood":{"seven_day":{"pct":99,"resets_at":"$(iso_in 3600)"}}}}}
JSON
STUB_DRY='{"event":"no-switch","reason":"all-at-limit"}' STUB_DRY_RC=3 "$SG" auto tick >/dev/null 2>&1
when="$(date -r $(( NOW + 3600 )) '+%a %H:%M')"
assert_contains "$(cat "$HOME/notes" 2>/dev/null)" "Every account is at its limit — nothing to switch to. personal has room again $when." "U52: the notice names the first account back and when"
rm -f "$HOME/notes"
# An account whose login is dead never "has room again".
jq '.accounts["2"].lastError = "invalid_grant"' "$B/cache/usage.json" > "$HOME/u.json" && mv "$HOME/u.json" "$B/cache/usage.json"
STUB_DRY='{"event":"no-switch","reason":"all-at-limit"}' STUB_DRY_RC=3 "$SG" auto tick >/dev/null 2>&1
assert_contains "$(cat "$HOME/notes" 2>/dev/null)" "work has room again $(date -r $(( NOW + 7200 )) '+%a %H:%M')" "U52: a dead login is skipped; the next account back is named"
rm -f "$HOME/notes"

# Top-15 #12: the instant swap with no room names who needs a login
acct() { printf '{"number":%s,"email":"%s@example.com","alias":"%s","active":%s,"usageStatus":"%s","usage":{"fiveHour":{"pct":%s,"resetsAt":"%s"},"sevenDay":{"pct":%s,"resetsAt":"%s"},"scoped":[{"name":"Fable","pct":%s,"resetsAt":"%s"}]}}' \
  "$1" "$2" "$2" "$([ "$1" = 2 ] && echo true || echo false)" "$3" "$4" "$(iso_in 86400)" "$5" "$(iso_in 86400)" "$6" "$(iso_in 86400)"; }
export STUB_LIST="{\"activeAccountNumber\":2,\"accounts\":[$(acct 1 work relogin_required 0 0 0),$(acct 2 personal ok 40 60 100)]}"
printf '{"session_id":"s1","error":"rate_limit","last_assistant_message":"You'"'"'ve reached your Fable limit · resets Thu 09:00"}' | "$SG" ratelimit >/dev/null 2>&1
assert_contains "$(cat "$HOME/notes" 2>/dev/null)" "Needs a new login: work: swap-guard login 1" "Top-15 #12: the no-room notice names the account that needs a login"
assert_absent "$(cat "$HOME/notes" 2>/dev/null)" "(or they need: swap-guard login)" "and not the old nameless hint"
rm -f "$HOME/notes"; unset STUB_LIST

# B3: keepalive, the ACTIVE account's login is dead
export STUB_LIST='{"accounts":[{"number":1,"email":"work@example.com","alias":"work","active":true,"usageStatus":"relogin_required"},{"number":2,"email":"personal@example.com","alias":"personal","active":false,"usageStatus":"relogin_required"}]}'
"$SG" keepalive tick >/dev/null 2>&1
n="$(cat "$HOME/notes" 2>/dev/null)"
assert_contains "$(printf '%s\n' "$n" | grep 'work')" "/login in Claude Code with the same account" "B3: the active account's notice gives the /login fix"
assert_absent "$(printf '%s\n' "$n" | grep 'work')" "swap-guard login 1" "B3: never swap-guard login for the active account"
assert_contains "$(printf '%s\n' "$n" | grep 'personal')" "swap-guard login 2" "control: an inactive dead account gets swap-guard login"
# With the memory watcher off the /login is not saved by itself: cswap add is a step.
rm -f "$HOME/notes" "$HOME/.claude-swap-backup"/keepalive-alerted-*; touch "$HOME/.claude-swap-backup/memwatch.off"
"$SG" keepalive tick >/dev/null 2>&1
assert_contains "$(grep 'work' "$HOME/notes" 2>/dev/null)" "then run: cswap add" "B3: watcher off: the /login fix includes cswap add"
rm -f "$HOME/.claude-swap-backup/memwatch.off"
unset STUB_LIST

# Top-15 #13, changed in 1.20.0: the burn guard no longer offers /handoff for a big
# context (ctx-watch's opt-in offer at 85% of the auto-compact window is the only one)
P="$HOME/.claude/projects/p"; mkdir -p "$P"
line() { jq -cn --arg id "$1" --argjson r "$2" '{type:"assistant", sessionId:"s", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:10, cache_read_input_tokens:$r, cache_creation_input_tokens:0}}}'; }
line m1 1000 > "$P/s.jsonl"
hookb() { printf '{"session_id":"s","transcript_path":"%s"}' "$P/s.jsonl" | "$SG" burn-guard --hook; }
hookb >/dev/null
line m2 300000 >> "$P/s.jsonl"
o="$(hookb)"
assert_eq "$o" "" "Top-15 #13: a 300k context brings no burn-guard note (no /handoff offer)"
rm -rf "$HOME"
finish
