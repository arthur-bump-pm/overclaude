#!/bin/bash
# swap-guard fleet status, schema 2: usage per account, login end dates as each Mac
# sees them, sessions with context %, auto-swap settings, data ages, and a Mac's own
# launchd-written report winning over an SSH read that cannot open the keychain.
# A stub ssh runs the real probe against fake per-host homes (no network).
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1

STUB="$HOME/stubbin"; mkdir -p "$STUB"
NOW=$(date +%s)
iso() { date -u -r $(( NOW - $1 )) '+%Y-%m-%dT%H:%M:%SZ'; }
U() { # U <week%> <fable%> <willLast> — a cswap usage object
  printf '{"sevenDay":{"pct":%s,"resetsAt":"%s","expectedPct":50,"aheadOfPace":false,"projectedExhaustionAt":"%s","willLastToReset":%s},"scoped":[{"name":"Fable","pct":%s,"resetsAt":"%s"}]}' \
    "$1" "$(iso -86400)" "$(iso -172800)" "$3" "$2" "$(iso -86400)"
}

# worker1: the SSH read cannot open the keychain; its own report (2 min old) can.
W1="$HOME/hosts/worker1"; WB="$W1/.claude-swap-backup"
mkdir -p "$W1/.local/bin" "$WB/cache" "$WB/ctx" "$W1/Library/LaunchAgents" "$W1/proj"
mkdir -p "$WB/configs"
printf '%s\n' '{"oauthAccount":{"organizationRateLimitTier":"default_claude_max_20x"},"secret":"must-not-leak"}' > "$WB/configs/.claude-config-1-work.json"
printf '1.11.0' > "$WB/kit-version"
LIVE='{"activeAccountNumber":1,"accounts":[{"number":1,"email":"work@example.com","alias":"work","active":true,"usageStatus":"token_expired","usage":null,"loginExpiresAt":"'"$(iso -1728000)"'"},{"number":2,"email":"personal@example.com","alias":"personal","active":false,"usageStatus":"keychain_unavailable","loginExpiresAt":null},{"number":3,"email":"dead@example.com","alias":"dead","active":false,"usageStatus":"relogin_required"},{"number":4,"email":"relog@example.com","alias":"relog","active":false,"usageStatus":"no_credentials","loginExpiresAt":"'"$(iso 3600)"'"}]}'
SELFL="{\"accounts\":[{\"number\":1,\"email\":\"work@example.com\",\"alias\":\"work\",\"active\":true,\"usageStatus\":\"ok\",\"usage\":$(U 40 12 true),\"loginExpiresAt\":\"$(iso -864000)\",\"usageFetchedAt\":\"$(iso 150)\",\"usageAgeSeconds\":1},{\"number\":2,\"email\":\"personal@example.com\",\"alias\":\"personal\",\"active\":false,\"usageStatus\":\"ok\",\"usage\":$(U 90 70 false),\"usageFetchedAt\":\"$(iso 400)\"},{\"number\":4,\"email\":\"relog@example.com\",\"alias\":\"relog\",\"active\":false,\"usageStatus\":\"ok\",\"loginExpiresAt\":\"$(iso -2592000)\",\"usageFetchedAt\":\"$(iso 150)\"}]}"
printf '{"schema":1,"reportedAt":%s,"mac":"worker1","kit":"1.11.0","list":%s}\n' "$(( NOW - 120 ))" "$SELFL" > "$WB/cache/self.json"
printf '{"checkedAt":%s,"accounts":[{"slot":"2","email":"personal@example.com","endsAt":%s}]}' "$NOW" "$(( NOW + 432000 ))" > "$WB/cache/logins.json"
printf '{"pct":71,"ts":%s}\n' "$NOW" > "$WB/ctx/s1.json"
printf '{"ts":"%s","action":"none","rc":2}\n{"ts":"%s","source":"ratelimit","action":"switched","from":"2","to":"1"}\n{"ts":"%s","action":"deferred","reason":"busy","trigger":"proactive","to":"2","busySessions":2}\n{"ts":"%s","action":"deferred","reason":"busy","trigger":"proactive","to":"2","busySessions":1}\n' \
  "$(iso 1500)" "$(iso 1300)" "$(iso 1200)" "$(iso 60)" > "$WB/auto.log"
touch "$WB/instant-swap.off"
plutil -create xml1 "$W1/Library/LaunchAgents/com.overclaude.autoswap.plist"
plutil -insert ProgramArguments -json '["/x/swap-guard","auto","tick","--threshold","95"]' "$W1/Library/LaunchAgents/com.overclaude.autoswap.plist"
printf '#!/bin/bash\n[ "$1 $2" = "list --json" ] && printf %%s %q\n' "$LIVE" > "$W1/.local/bin/cswap"
printf '#!/bin/bash\ncase "$1" in sessions) echo %q;; keepalive) echo %q;; esac\n' \
  "[{\"pid\":1,\"sessionId\":\"s1\",\"cwd\":\"$W1/proj\",\"name\":null,\"status\":\"busy\"},{\"pid\":2,\"sessionId\":\"s2\",\"cwd\":\"/elsewhere\",\"name\":null,\"status\":\"idle\"},{\"pid\":3,\"sessionId\":\"s3\",\"cwd\":\"/x\",\"name\":\"Live one\",\"status\":\"idle\"},{\"pid\":4,\"sessionId\":\"s4\",\"cwd\":\"/y/myproject\",\"name\":\"myproject-1d\",\"status\":\"idle\"},{\"pid\":5,\"sessionId\":\"s5\",\"cwd\":\"/z\",\"status\":\"idle\"}]" '{"loaded":true}' > "$W1/.local/bin/swap-guard"
chmod +x "$W1/.local/bin/"*
# Session names: s1 renamed twice (last wins), s2 has only Claude Code's title.
mkdir -p "$W1/.claude/projects/-p"
printf '%s\n' '{"type":"custom-title","customTitle":"first","sessionId":"s1"}' '{"type":"ai-title","aiTitle":"Auto","sessionId":"s1"}' \
  '{"type":"custom-title","customTitle":"Billing fix","sessionId":"s1"}' > "$W1/.claude/projects/-p/s1.jsonl"
printf '%s\n' '{"type":"ai-title","aiTitle":"Docs pass","sessionId":"s2"}' > "$W1/.claude/projects/-p/s2.jsonl"
# s4 carries Claude Code's automatic name (folder + 2 characters): its title wins, the
# latest one. s5 comes from an older kit with no name field at all.
printf '%s\n' '{"type":"ai-title","aiTitle":"Old title","sessionId":"s4"}' '{"type":"ai-title","aiTitle":"Fix the parser","sessionId":"s4"}' > "$W1/.claude/projects/-p/s4.jsonl"
printf '%s\n' '{"type":"ai-title","aiTitle":"Plain list","sessionId":"s5"}' > "$W1/.claude/projects/-p/s5.jsonl"

# worker2: an older kit — no self report, no login cache: the live read stands as is.
W2="$HOME/hosts/worker2"; mkdir -p "$W2/.local/bin" "$W2/.claude-swap-backup"
printf '1.10.2' > "$W2/.claude-swap-backup/kit-version"
printf '#!/bin/bash\n[ "$1 $2" = "list --json" ] && printf %%s %q\n' \
  "{\"accounts\":[{\"number\":1,\"email\":\"work@example.com\",\"alias\":\"work\",\"active\":true,\"usageStatus\":\"ok\",\"usage\":$(U 41 13 true),\"loginExpiresAt\":\"$(iso -500000)\",\"usageFetchedAt\":\"$(iso 600)\"}]}" > "$W2/.local/bin/cswap"
printf '#!/bin/bash\ncase "$1" in sessions) echo "[]";; keepalive) echo %q;; esac\n' '{"loaded":false}' > "$W2/.local/bin/swap-guard"
chmod +x "$W2/.local/bin/"*

cat > "$STUB/ssh" <<'EOF'
#!/bin/bash
while [ $# -gt 0 ] && [ "$1" != "--" ]; do shift; done; shift
h="$1"; shift
[ -d "$HOME/hosts/$h" ] || exit 255
HOME="$HOME/hosts/$h" PATH="/usr/bin:/bin:/usr/sbin:/sbin" bash -c "$*"
EOF
# This Mac: work is active here too, with the freshest reading (30 s).
cat > "$STUB/cswap" <<EOF
#!/bin/bash
[ "\$1 \$2" = "list --json" ] && printf '%s\n' '{"accounts":[{"number":1,"email":"work@example.com","alias":"work","active":true,"usageStatus":"ok","usage":$(U 50 20 true),"loginExpiresAt":"$(iso -900000)","usageFetchedAt":"$(iso 30)"},{"number":2,"email":"personal@example.com","alias":"personal","active":false,"usageStatus":"ok","usage":$(U 90 70 false),"loginExpiresAt":"$(iso -900000)","usageFetchedAt":"$(iso 30)"}]}'
EOF
chmod +x "$STUB/ssh" "$STUB/cswap"
export PATH="$STUB:$PATH"
B="$HOME/.claude-swap-backup"
printf '[{"name":"primary","plan":"plus","asOf":%s,"windows":[{"pct":30,"resetsAt":%s,"label":"week"}]}]\n' "$NOW" "$(( NOW + 3600 ))" > "$B/cache/codex-usage.json"
# worker1's own Codex reading: the same login as here under another folder name, 5 minutes
# newer; and one only that Mac has, in its ~/.codex, named by codex-swap.
W1CX="[{\"name\":\"team\",\"home\":\"$W1/.codex-accounts/team\",\"active\":true,\"identity\":\"aaa\",\"source\":\"live\",\"plan\":\"plus\",\"asOf\":$NOW,\"windows\":[{\"pct\":64,\"resetsAt\":$(( NOW + 3600 )),\"label\":\"week\"}]},{\"name\":\"primary\",\"home\":\"$W1/.codex\",\"active\":false,\"identity\":\"bbb\",\"source\":\"live\",\"plan\":\"pro\",\"asOf\":$(( NOW - 7200 )),\"limitReached\":\"rate_limit_reached\",\"windows\":[{\"pct\":100,\"resetsAt\":$(( NOW - 60 )),\"label\":\"week\"}]}]"
printf '%s\n' "$W1CX" > "$WB/cache/codex-usage.json"
printf '{"hosts":[{"name":"worker1"},{"name":"worker2"},{"name":"gone"}]}\n' > "$B/fleet.json"

mkdir -p "$HOME/.codex" "$W1/.codex" "$W1/.codex-accounts/team" "$W1/.codex-accounts/bad.name"
printf 'team\n' > "$W1/.codex-accounts/.active"
printf 'codex-spare\n' > "$W1/.codex-accounts/.primary-name"

mkdir -p "$W1/.codex-accounts/team/sessions/2026/12/02"
printf '%s\n' 'PRIVATE PROMPT SHOULD NEVER LEAVE FILE' > "$W1/.codex-accounts/team/sessions/2026/12/02/rollout-test-session.jsonl"
st="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status)"
assert_eq "$(printf '%s' "$st" | jq -r .schema)" "2" "status says schema 2"
assert_eq "$(printf '%s' "$st" | jq -r '[(.checkedAt | type), (.macs | length)] | join(",")')" "number,4" "checkedAt and one row per Mac, as before"
# Old keys stay (statusline, doctor and fleet swap read them).
for k in name online host kit claude overclaude sessions busy accounts dead keepalive load memGB cpus; do
  assert_eq "$(printf '%s' "$st" | jq -r --arg k "$k" '.macs[] | select(.name == "worker1") | has($k)')" "true" "old key $k kept"
done
assert_eq "$(printf '%s' "$st" | jq -r '.macs[] | select(.name == "gone") | .online')" "false" "an unreachable Mac is still just offline"
# Once it has answered before, an offline Mac keeps when that was (not its accounts).
jq -c --argjson t "$(( NOW - 600 ))" '.macs |= map(if .name == "gone" then . + {online:true, reportedAt:$t, accounts:[{email:"old@example.com"}]} else . end)' \
  "$HOME/.claude-swap-backup/cache/fleet.json" > "$HOME/fc.tmp" && mv "$HOME/fc.tmp" "$HOME/.claude-swap-backup/cache/fleet.json"
g="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -c '.macs[] | select(.name == "gone")')"
assert_eq "$(printf '%s' "$g" | jq -r '[.online, .stale, .reportedAt, (.dataAgeSec >= 600), (.accounts == null)] | map(tostring) | join(",")')" "false,true,$(( NOW - 600 )),true,true" "an offline Mac keeps its last read time, not its old accounts"
g="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -c '.macs[] | select(.name == "gone")')"
assert_eq "$(printf '%s' "$g" | jq -r .reportedAt)" "$(( NOW - 600 ))" "and still while it stays offline"
me="$(printf '%s' "$st" | jq -c '.macs[0]')"
assert_eq "$(printf '%s' "$me" | jq -r '[.self, .source, .macName] | join(",")')" "true,self,testmac" "this Mac: read in place, with its fleet name"
assert_eq "$(printf '%s' "$me" | jq -c .codexProfiles)" '[{"name":"primary","selected":false}]' "local profile evidence does not invent a selection"
assert_eq "$(printf '%s' "$st" | jq -c '.macs[] | select(.name == "worker1") | .codexProfiles')" '[{"name":"primary","selected":false},{"name":"team","selected":true}]' "remote profile names are sanitized and marker selection is reported"

w="$(printf '%s' "$st" | jq -c '.macs[] | select(.name == "worker1")')"
assert_eq "$(printf '%s' "$w" | jq -r '.codexSessions[] | [.profile, .file, (.updatedAt | type)] | join(",")')" "team,rollout-test-session.jsonl,number" "recent Codex session metadata names the profile and file"
assert_eq "$(printf '%s' "$st" | grep -c 'PRIVATE PROMPT SHOULD NEVER LEAVE FILE')" "0" "recent session probe never emits transcript contents"
a1="$(printf '%s' "$w" | jq -c '.accounts[] | select(.email == "work@example.com")')"
assert_eq "$(printf '%s' "$a1" | jq -r .plan)" "default_claude_max_20x" "remote account plan comes from its config metadata"
assert_eq "$(printf '%s' "$st" | jq -r '.usage[] | select(.email == "work@example.com") | .plan')" "default_claude_max_20x" "fleet account retains available plan"
assert_eq "$(printf '%s' "$st" | jq -r '.usage[] | select(.alias == "codex") | .plan')" "plus" "Codex plan comes from its usage cache"
assert_eq "$(printf '%s' "$st" | grep -c 'must-not-leak')" "0" "config secrets never appear in fleet output"
assert_eq "$(printf '%s' "$a1" | jq -r '[.status, .source, .liveStatus] | join(",")')" "ok,self-report,token_expired" "a keychain-blind SSH read gives way to the Mac's own report"
assert_eq "$(printf '%s' "$a1" | jq -r '[.sevenDay.pct, .fable.pct, .sevenDay.willLastToReset, .sevenDay.expectedPct] | join(",")')" "40,12,true,50" "week %, Fable % and pace from that report"
assert_eq "$(printf '%s' "$a1" | jq -r '[.alias, .active, .number] | join(",")')" "work,true,1" "alias and active state from the live read"
assert_eq "$(printf '%s' "$a1" | jq -r .loginExpiresAt)" "$(iso -1728000)" "token_expired read the real login: its date wins over an older self report's"
age="$(printf '%s' "$a1" | jq -r .usageAgeSeconds)"
[ "$age" -ge 150 ] && [ "$age" -lt 200 ] && pass || fail "data age is worked out from the fetch time, not copied" "$age"
a2="$(printf '%s' "$w" | jq -c '.accounts[] | select(.email == "personal@example.com")')"
assert_eq "$(printf '%s' "$a2" | jq -r .loginExpiresAt)" "$(date -u -r $(( NOW + 432000 )) '+%Y-%m-%dT%H:%M:%SZ')" "no date in either read → that Mac's login cache"
assert_eq "$(printf '%s' "$w" | jq -r '.accounts[] | select(.alias == "dead") | "\(.status),\(.source)"')" "relogin_required,live" "a real verdict from the live read stands"
# Re-logged in at the Mac (keychain), while a leftover credentials file from the old
# login is all SSH can see: no_credentials + the old, past end date. Its report wins.
a4="$(printf '%s' "$w" | jq -c '.accounts[] | select(.alias == "relog")')"
assert_eq "$(printf '%s' "$a4" | jq -r '[.status, .source, .liveStatus] | join(",")')" "ok,self-report,no_credentials" "a re-login SSH cannot see gives way to the Mac's own report"
assert_eq "$(printf '%s' "$a4" | jq -r .loginExpiresAt)" "$(iso -2592000)" "and its new login end date, not the leftover file's"
assert_eq "$(printf '%s' "$w" | jq -c .dead)" '["dead@example.com"]' "dead logins as before"
assert_eq "$(printf '%s' "$w" | jq -r '[.activeAlias, .source, .autoThreshold, .instantSwap] | join(",")')" "work,self,95,false" "active alias, source (its own report), auto threshold, instant swap"
sa="$(printf '%s' "$w" | jq -r .selfReportAgeSec)"
[ "$sa" -ge 120 ] && [ "$sa" -lt 170 ] && pass || fail "the self report's age" "$sa"
assert_eq "$(printf '%s' "$w" | jq -r .reportedAt)" "$(( NOW - 120 ))" "reportedAt is the report's time"
da="$(printf '%s' "$w" | jq -r .dataAgeSec)"
[ "$da" -ge 120 ] && [ "$da" -lt 170 ] && pass || fail "dataAgeSec is the report's age" "$da"
assert_le "$(( $(date +%s) - $(printf '%s' "$w" | jq -r .readAt) ))" 30 "readAt: when the SSH read ran"
assert_eq "$(printf '%s' "$w" | jq -r '[.deferred.since, .deferred.busySessions, .deferred.to] | join(",")')" "$(iso 1200),1,2" "a waiting swap: since its first deferral, other sources ignored"
assert_eq "$(printf '%s' "$w" | jq -c '[.sessionList[] | [.sessionId, .cwd, .status, .ctxPct]]')" '[["s1","~/proj","busy",71],["s2","/elsewhere","idle",null],["s3","/x","idle",null],["s4","/y/myproject","idle",null],["s5","/z","idle",null]]' "sessions with context %"
assert_eq "$(printf '%s' "$w" | jq -c '[.sessionList[] | .name]')" '["Billing fix","Docs pass","Live one","Fix the parser","Plain list"]' "names: /rename, else a set name, else the latest title (beats an automatic name, and works with no name field)"

w2="$(printf '%s' "$st" | jq -c '.macs[] | select(.name == "worker2")')"
assert_eq "$(printf '%s' "$w2" | jq -r '[.accounts[0].source, .accounts[0].sevenDay.pct, .selfReportedAt, .autoThreshold, .deferred, .source] | map(tostring) | join(",")')" "live,41,null,null,null,ssh" "an older kit: the live read, nothing invented, source ssh"

u="$(printf '%s' "$st" | jq -c '.usage[] | select(.email == "work@example.com")')"
assert_eq "$(printf '%s' "$u" | jq -r '[.sevenDay.pct, .usageFrom, .room, .best, .fable.pct] | join(",")')" "50,this Mac,50,true,20" "usage per account: the freshest reading wins; room and best"
assert_eq "$(printf '%s' "$u" | jq -c .activeOn)" '["this Mac","worker1","worker2"]' "and the Macs it is active on"
assert_eq "$(printf '%s' "$st" | jq -r '.usage[] | select(.email == "personal@example.com") | [.room, (.best // false)] | join(",")')" "10,false" "an account that will not last is not best while one that lasts has room"
assert_eq "$(printf '%s' "$st" | jq -r '.usage[] | select(.alias == "codex") | [.alias, .room] | join(",")')" "codex,70" "Codex limits are listed too"
assert_eq "$(jq -r .schema "$B/cache/fleet.json")" "2" "the cache gets the new shape"

txt="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status --text)"
assert_contains "$txt" "room left: " "text view ends with room per account"
assert_contains "$txt" "work 50% (best) on this Mac/worker1/worker2" "naming the best account and its Macs"
assert_contains "$txt" "ctx 71%" "and context fill per Mac"
assert_contains "$txt" "codex 70%" "the primary Codex account keeps its default name"
txt="$(OVERCLAUDE_CODEX_PRIMARY_NAME=codex-hello SWAP_FLEET_DEADLINE=10 "$SG" fleet status --text)"
assert_contains "$txt" "codex-hello 70%" "and the Huddle name when one is set"
sl="$(echo '{"model":{"display_name":"M"}}' | SWAP_NO_REFRESH=1 bash "$SL" | strip_ansi)"
assert_contains "$sl" "↳ fleet 3/4 macs" "the statusline still reads the cache"

# best is judged per Mac, by THAT Mac's login: work's login here ends in 2 h, so it is
# not this Mac's best even though the workers' logins of it run for days.
cp "$STUB/cswap" "$STUB/cswap.keep"
perl -pe "s/\"loginExpiresAt\":\"[^\"]*\"/\"loginExpiresAt\":\"$(iso -7200)\"/" "$STUB/cswap.keep" > "$STUB/cswap"
st2="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status)"
assert_eq "$(printf '%s' "$st2" | jq -r '[.usage[] | select(.best) | .alias] | join(",")')" "personal" "this Mac's own login of the roomiest account ends within 6 h: not best; with nothing else that lasts, the one with room left is"
assert_eq "$(printf '%s' "$st2" | jq -r '[.macs[] | select(.online) | "\(.name)=\(.bestTarget)"] | join(",")')" "this Mac=personal,worker1=work,worker2=work" "each Mac's bestTarget uses its own login dates"
assert_eq "$(printf '%s' "$st" | jq -r '.macs[0].bestTarget')" "work" "with a long login here, work is this Mac's bestTarget"
mv "$STUB/cswap.keep" "$STUB/cswap"
# No projection yet (cswap leaves willLastToReset out at low use): still a target.
cp "$STUB/cswap" "$STUB/cswap.keep"
sed -i '' 's/"willLastToReset":true/"willLastToReset":null/g' "$STUB/cswap"
assert_eq "$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -r '.macs[0].bestTarget')" "work" "an account with no projection counts as lasting"
mv "$STUB/cswap.keep" "$STUB/cswap"

# A long session's log is searched for its name fast enough that its Mac never misses the
# deadline over it: 300 MB, with the title at the start, a quote in it, and look-alikes.
BIG="$W1/.claude/projects/-p/s2.jsonl"
printf '%s\n' '{"type":"ai-title","aiTitle":"Old","sessionId":"s2"}' '{"type":"ai-title","aiTitle":"Say \"go\" twice","sessionId":"s2"}' \
  '{"type":"user","message":{"content":"text with \"aiTitle\":\"not this\" in it"}}' > "$BIG"
perl -e 'my $l = "{\"type\":\"assistant\",\"text\":\"" . ("abc \\\"x\\\" " x 8000) . "\"}\n"; print $l for 1 .. int(3e8 / length $l)' >> "$BIG"
rm -f "$WB/cache/session-titles/"*
t0=$(date +%s)
big="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -r '.macs[] | select(.name == "worker1") | "\(.online) \(.sessionList[] | select(.sessionId == "s2") | .name)"')"
el=$(( $(date +%s) - t0 ))
assert_eq "$big" 'true Say "go" twice' "a 300 MB session log keeps its Mac online, with the session's name"
assert_eq "$([ "$el" -le 6 ] && echo yes || echo "no ($el s)")" "yes" "and is searched in a few seconds"
printf '%s\n' '{"type":"ai-title","aiTitle":"Docs pass","sessionId":"s2"}' > "$BIG"; rm -f "$WB/cache/session-titles/"*

# Codex accounts come from every Mac's own reading, one row per login.
jq -c --argjson t "$(( NOW - 300 ))" '.[0] += {identity: "aaa", asOf: $t, active: true, source: "live"}' "$B/cache/codex-usage.json" > "$HOME/cx.t" && mv "$HOME/cx.t" "$B/cache/codex-usage.json"
printf '%s\n' "$W1CX" > "$WB/cache/codex-usage.json"
cx="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -c '[.usage[] | select(.kind == "codex")]')"
assert_eq "$(printf '%s' "$cx" | jq -r '[.[].alias] | join(",")')" "codex,codex-codex-spare" "one row per Codex login, whatever its folder is called on each Mac"
assert_eq "$(printf '%s' "$cx" | jq -r '.[0] | [.windows[0].pct, .room, .usageFrom, .plan] | map(tostring) | join(",")')" "64,36,worker1,plus" "the freshest reading wins, from any Mac"
assert_eq "$(printf '%s' "$cx" | jq -r '.[0].codexOn | map("\(.mac)/\(.profile)/\(.active)") | join(",")')" "this Mac/primary/true,worker1/team/true" "and says where it is signed in"
assert_eq "$(printf '%s' "$cx" | jq -r '.[1] | [.windows[0].pct, .windows[0].resetsAt, .limitReached, .room] | map(tostring) | join(",")')" "0,null,null,100" "a week whose reset has passed since the reading is empty again"
assert_eq "$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | grep -c '"home"')" "0" "Codex folder paths stay on their Mac"
# An old reading is refreshed by the read itself, not only by a statusline or History.
mkdir -p "$HOME/.codex/sessions/2026/12/02"
printf '{"timestamp":"%s","payload":{"rate_limits":{"primary":{"used_percent":77.0,"window_minutes":10080,"resets_at":%s},"secondary":null}}}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(( NOW + 3600 ))" > "$HOME/.codex/sessions/2026/12/02/rollout-new.jsonl"
cp "$B/cache/codex-usage.json" "$HOME/codex.keep"
jq -c --arg h "$HOME/.codex" --argjson t "$(( NOW - 90000 ))" '.[0] += {home: $h, asOf: $t}' "$HOME/codex.keep" > "$B/cache/codex-usage.json"
touch -t 202601010000 "$B/cache/codex-usage.json"; rm -f "$B/cache/codex-usage.lock"; rm -f "$WB/cache/codex-usage.json"
printf '[]' > "$WB/cache/codex-usage.json"
assert_eq "$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -r '.usage[] | select(.alias == "codex") | .windows[0].pct | floor')" "77" "fleet status refreshes an old Codex reading itself"
mv "$HOME/codex.keep" "$B/cache/codex-usage.json"

# A failure in the per-account part never blanks the answer or the cache: the old
# (schema 1) object stands.
printf '[{"name":"primary","windows":"broken"}]\n' > "$B/cache/grok-usage.json"
st3="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status)"; rc=$?
assert_eq "$rc,$(printf '%s' "$st3" | jq -r '[(.macs | length), (.schema // "none"), (.macs[] | select(.name == "worker1") | .sessions)] | map(tostring) | join(",")')" "0,4,none,5" "a broken usage part falls back to the old shape"
assert_eq "$(jq -r '.macs | length' "$B/cache/fleet.json")" "4" "and the cache is never emptied"
rm -f "$B/cache/grok-usage.json"
# A broken Codex cache costs only its own numbers.
cp "$B/cache/codex-usage.json" "$HOME/codex.keep"
printf '[{"name":"primary","windows":"broken"}]\n' > "$B/cache/codex-usage.json"
assert_eq "$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -r '[.schema, (.usage[] | select(.alias == "codex") | .room)] | map(tostring) | join(",")')" "2,null" "a broken Codex reading leaves the rest standing"
mv "$HOME/codex.keep" "$B/cache/codex-usage.json"

# fleet swap judges a worker's targets by what SSH saw, never by a self report: with
# work capped here, personal (keychain_unavailable over SSH, ok in its report) is no target.
cp "$STUB/cswap" "$STUB/cswap.keep"
sed 's/"pct":50,/"pct":100,/' "$STUB/cswap.keep" > "$STUB/cswap"
sed -i '' 's/"pct":90,"resetsAt":"[^"]*","expectedPct":50,"aheadOfPace":false,"projectedExhaustionAt":"[^"]*","willLastToReset":false/"pct":10,"willLastToReset":true/' "$STUB/cswap"
plan="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet swap --dry-run | jq -r '.[] | select(.name == "worker1") | "\(.action) \(.reason // .to)"')"
assert_eq "$plan" "none no-account-with-room-there" "fleet swap never targets an account only a self report calls ok"
mv "$STUB/cswap.keep" "$STUB/cswap"

# A self report older than SELF_REPORT_MAX_AGE (3 h) is ignored: the live read stands.
jq -c --argjson t "$(( NOW - 11000 ))" '.reportedAt = $t' "$WB/cache/self.json" > "$WB/s.tmp" && mv "$WB/s.tmp" "$WB/cache/self.json"
w="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -c '.macs[] | select(.name == "worker1")')"
assert_eq "$(printf '%s' "$w" | jq -r '[(.accounts[] | select(.alias == "work") | .status, .source), .source] | join(",")')" "token_expired,live,ssh" "a stale self report is not used"

# worker2 names "work" but its live login reads another account (it carries
# personal's exact reset): flagged, and this Mac's reading still wins even when
# worker2's is fresher.
PRESET="$(iso -200000)"
sed -i '' "s/\"pct\":90,\"resetsAt\":\"[^\"]*\"/\"pct\":90,\"resetsAt\":\"$PRESET\"/" "$STUB/cswap"
printf '#!/bin/bash\n[ "$1 $2" = "list --json" ] && printf %%s %q\n' \
  "{\"accounts\":[{\"number\":1,\"email\":\"work@example.com\",\"alias\":\"work\",\"active\":true,\"usageStatus\":\"ok\",\"usage\":{\"sevenDay\":{\"pct\":97,\"resetsAt\":\"$PRESET\"}},\"usageFetchedAt\":\"$(iso 1)\"}]}" > "$W2/.local/bin/cswap"
u="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -c '.usage[] | select(.email == "work@example.com")')"
assert_eq "$(printf '%s' "$u" | jq -c .suspectOn)" '["worker2"]' "a Mac whose reading resets far from this Mac's is flagged"
assert_eq "$(printf '%s' "$u" | jq -r '[.sevenDay.pct, .usageFrom] | join(",")')" "50,this Mac" "this Mac's own reading wins over a fresher one elsewhere"
# A stale reading from before a weekly reset (days off, matching no other account): not flagged.
PRESET="$(iso 600000)"
printf '#!/bin/bash\n[ "$1 $2" = "list --json" ] && printf %%s %q\n' \
  "{\"accounts\":[{\"number\":1,\"email\":\"work@example.com\",\"alias\":\"work\",\"active\":true,\"usageStatus\":\"ok\",\"usage\":{\"sevenDay\":{\"pct\":97,\"resetsAt\":\"$PRESET\"}},\"usageFetchedAt\":\"$(iso 1)\"}]}" > "$W2/.local/bin/cswap"
u="$(SWAP_FLEET_DEADLINE=10 "$SG" fleet status | jq -c '.usage[] | select(.email == "work@example.com")')"
assert_eq "$(printf '%s' "$u" | jq -c .suspectOn)" '[]' "an old reading from before a reset is not a wrong login"

rm -rf "$HOME"
finish
