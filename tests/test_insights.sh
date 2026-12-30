#!/bin/bash
# swap-guard insights: history merged across Macs (here only this Mac): work per account,
# hours, sessions with folder and title, per-day split, usage-history rows and swaps.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 2
ST="$HOME/.claude-swap-backup"; NOW=$(date +%s); D=86400
loc() { date -r "$1" '+%Y-%m-%d %H:%M:%S'; }
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
{ echo "$(loc $((NOW - 4 * D))),100 - INFO - Switched from account 2 to 1"
  echo "$(loc $((NOW - 5 * D / 2))),100 - INFO - Switched from account 1 to 2"; } > "$ST/claude-swap.log"
T="$HOME/.claude/projects/-w"; mkdir -p "$T"
msg() { # msg <session> <id> <epoch> <model> <in> <out>
  jq -cn --arg s "$1" --arg id "$2" --arg ts "$(iso "$3")" --arg m "$4" --argjson i "$5" --argjson o "$6" --arg cwd "$HOME/myproject" \
    '{type:"assistant", timestamp:$ts, sessionId:$s, cwd:$cwd, message:{id:$id, model:$m, usage:{input_tokens:$i, output_tokens:$o}}}'
}
{ echo '{"type":"ai-title","aiTitle":"Build the thing","sessionId":"s1"}'
  msg s1 A $((NOW - 3 * D)) claude-opus-5-5 1000000 1000000            # work: $4 + $20
  msg s1 A $((NOW - 3 * D)) claude-opus-5-5 1000000 1000000            # streamed twice → once
  msg s1 B $((NOW - 2 * D)) claude-fable-5-1 1000000 0                 # personal: $10
} > "$T/s1.jsonl"
{ echo '{"type":"user","isMeta":true,"message":{"content":"<local-command-caveat>x</local-command-caveat>"}}'
  echo '{"type":"user","message":{"content":"fix the   login page please"}}'
  msg s2 C $((NOW - 2 * D + 7200)) claude-sonnet-5-5 1000000 0; } > "$T/s2.jsonl"   # personal: $2
{ echo '{"type":"custom-title","customTitle":"old name","sessionId":"s4"}'; echo '{"type":"ai-title","aiTitle":"Auto","sessionId":"s4"}'
  echo '{"type":"custom-title","customTitle":"my \"quoted\" name \\ ok","sessionId":"s4"}'
  msg s4 F $((NOW - D)) claude-haiku-5-5 1000 0; } > "$T/s4.jsonl"
{ H0=$(( (NOW - D) / 3600 * 3600 ))
  jq -cn --arg ts "$(iso $((H0 + 60)))" '{ts:$ts, mac:"OwnHostName", acct:"personal", active:true, w:97, fable:12, resetsAt:$ts}'
  jq -cn --arg ts "$(iso $((H0 + 1800)))" '{ts:$ts, mac:"OwnHostName", acct:"personal", active:true, w:40, fable:12, resetsAt:$ts}'
  jq -cn --arg ts "$(iso $((NOW - D / 2)))" '{ts:$ts, mac:"OwnHostName", ev:"swap", from:"personal", to:"work", by:"instant"}'
  echo 'not json'
} > "$ST/usage-history.jsonl"

# Grok snapshots can contain several windows; only the weekly quota enters this history.
jq -cn --argjson t "$((NOW - D))" '{kind:"grok",name:"primary",asOf:$t,plan:"super",windows:[{id:"weekly",pct:63,windowMinutes:10080},{id:"short",pct:92,windowMinutes:300}]}' > "$ST/grok-usage-history.jsonl"
jq -cn --argjson t "$((NOW - 9 * D))" '{kind:"grok",name:"primary",asOf:$t,windows:[{id:"weekly",pct:99}]}' >> "$ST/grok-usage-history.jsonl"
echo 'not json' >> "$ST/grok-usage-history.jsonl"

for account in "$HOME/.codex" "$HOME/.codex-accounts/work"; do
  mkdir -p "$account/sessions"
  jq -cn --arg ts "$(iso $((NOW - D)))" '{timestamp:$ts, type:"event_msg", payload:{type:"token_count",
    rate_limits:{primary:{window_minutes:10081,used_percent:0,resets_at:1893456000},secondary:{window_minutes:300,used_percent:42}}}}' > "$account/sessions/rollout-test.jsonl"
done
# The same login recorded under another profile on another Mac.
for name in primary work; do
  root="$HOME/.codex"; [ "$name" = primary ] || root="$HOME/.codex-accounts/$name"
  { printf '{"type":"session_meta","payload":{"creator_account_id":"%s","creator_user_id":"user"}}\n' "$name"
    cat "$root/sessions/rollout-test.jsonl"
  } > "$root/sessions/meta.tmp"
  mv "$root/sessions/meta.tmp" "$root/sessions/rollout-test.jsonl"
done
# A session carries cumulative totals: pre-range baseline and repeated snapshots do not count twice.
CX="$HOME/.codex-accounts/work/sessions/rollout-activity.jsonl"
{ jq -cn --arg cwd "$HOME/project" '{type:"session_meta",payload:{id:"cx-session",cwd:$cwd,creator_account_id:"work",creator_user_id:"user"}}'
  for pair in "$((NOW - 8 * D)):100" "$((NOW - 2 * D)):150" "$((NOW - 2 * D)):150" "$((NOW - D)):190"; do
    t="${pair%%:*}"; n="${pair##*:}"
    jq -cn --arg ts "$(iso "$t")" --argjson n "$n" '{timestamp:$ts,type:"event_msg",payload:{type:"token_count",info:{total_token_usage:{total_tokens:$n}}}}'
  done
  jq -cn --arg ts "$(iso "$((NOW - D / 2))")" '{timestamp:$ts,type:"event_msg",payload:{type:"token_count",info:{total_token_usage:{total_tokens:190.5}}}}'
} > "$CX"
# One session on two models, the second one without a list price.
{ jq -cn '{type:"session_meta",payload:{id:"cx-models",cwd:"/tmp/x",creator_account_id:"work",creator_user_id:"user"}}'
  use() { jq -cn --arg ts "$(iso "$((NOW - D))")" --argjson i "$1" --argjson c "$2" --argjson o "$3" \
    '{timestamp:$ts,type:"event_msg",payload:{type:"token_count",info:{total_token_usage:{input_tokens:$i,cached_input_tokens:$c,output_tokens:$o,total_tokens:($i+$o)}}}}'; }
  echo '{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}'; use 2000000 1000000 100000
  echo '{"type":"turn_context","payload":{"model":"codex-auto-review"}}'; use 2500000 1000000 100000
  # The counter starts over: the new count is all new, part by part.
  echo '{"type":"turn_context","payload":{"model":"gpt-6.1-terra"}}'; use 1200000 1000000 50000
} > "$HOME/.codex-accounts/work/sessions/rollout-models.jsonl"
export OVERCLAUDE_MAC_NAME=test-mac
o="$("$SG" insights --days 7)"
assert_eq "$(printf '%s' "$o" | jq -r '[.codexActivity[] | select(.session == "cx-session") | .tokens] | add')" "90" "Codex counts only new in-range tokens and deduplicates snapshots"
assert_eq "$(printf '%s' "$o" | jq -r '.codexActivity[] | select(.session == "cx-session") | [.account,.mac,.folder] | join("|")' | sort -u)" "work|test-mac|~/project" "Codex activity keeps account, fleet Mac and folder"
assert_eq "$(printf '%s' "$o" | jq -c '.codexActivity[] | select(.session == "cx-models") | [.models["gpt-6.1-terra"].usd, .models["gpt-6.3-astra"], .models["codex-auto-review"]]')" \
  '[0.5,{"tokens":2100000,"input":2000000,"cached":1000000,"output":100000,"usd":12.4},{"tokens":500000,"input":500000,"cached":0,"output":0}]' \
  "Codex split by model: exact tokens, a value where there is a price ($8 + $0.40 + $4), and one without a price hides nothing"
assert_eq "$(printf '%s' "$o" | jq -c '[.grokQuota[] | [.account,.pct]]')" '[["primary",63]]' "Grok weekly readings collected and out-of-range and short windows ignored"
assert_eq "$(printf '%s' "$o" | jq -c '[.codexQuota[] | [.account,.minutes,.pct]] | sort')" '[["primary",300,42],["primary",10080,0],["work",300,42],["work",10080,0]]' "both quota windows for each Codex home"
assert_eq "$(printf '%s' "$o" | jq -c '[.codexQuota[] | [.minutes, .r]] | unique')" '[[300,null],[10080,1893456000]]' "a reading keeps when its week resets, where the log says it"
assert_eq "$(printf '%s' "$o" | jq '[.claudeActivity[] | select(.session == "s1") | .usd] | add | round')" "34" "Claude session-hour records preserve dollar estimates"
assert_eq "$(printf '%s' "$o" | jq '[.claudeActivity[] | select(.session == "s1")] | length')" "2" "Claude session-hour records group streamed messages and account hours"
assert_eq "$(printf '%s' "$o" | jq -c '[.claudeActivity[] | select(.session == "s1") | .models | map_values(round)] | sort_by(keys[0])')" '[{"fable":10},{"opus":24}]' "Claude session-hour records split value by model family"
assert_eq "$(printf '%s' "$o" | jq '[.claudeActivity[] | .models | add] | add | round')" "36" "model splits add up to the total"
assert_eq "$(printf '%s' "$o" | jq -r '.totalUsd | round')" "36" "total = 24 + 10 + 2 (+ a tiny haiku), streamed message once"
assert_eq "$(printf '%s' "$o" | jq -r '[.macs[] | .answered] | join(",")')" "true" "this Mac answered"
assert_eq "$(printf '%s' "$o" | jq -r '.accounts[] | select(.alias == "work") | .usd | round')" "24" "work before the switch"
assert_eq "$(printf '%s' "$o" | jq -r '.accounts[] | select(.alias == "personal") | .usd | round')" "12" "personal after it"
assert_eq "$(printf '%s' "$o" | jq -r '.accounts[] | select(.alias == "personal") | .activeHours')" "3" "hours with work on personal"
assert_eq "$(printf '%s' "$o" | jq -r '.sessions[0] | [.title, .folder, (.usd | round), (.accounts | length)] | join("|")')" "Build the thing|~/myproject|34|2" \
  "the biggest session, its title, folder (home as ~) and both accounts"
assert_eq "$(printf '%s' "$o" | jq -r '.sessions[] | select(.session == "s2") | .title')" "fix the login page please" "no title: the first message typed (meta lines skipped)"
assert_eq "$(printf '%s' "$o" | jq -r '.sessions[] | select(.session == "s4") | .title')" 'my "quoted" name \ ok' "a /rename name wins, the last one, quotes and backslashes intact"
assert_eq "$(printf '%s' "$o" | jq -r '.folders[0] | [.folder, .sessions] | join("|")')" "~/myproject|3" "work per folder"
assert_eq "$(printf '%s' "$o" | jq -r '[.daily[] | .usd] | add | round')" "36" "days add up to the total"
assert_eq "$(printf '%s' "$o" | jq -r '.accounts[] | select(.alias == "personal") | .series[0].w')" "40" "week % from the usage history: the hour's latest reading (an early reset shows its low)"
assert_eq "$(printf '%s' "$o" | jq -r '.swaps[0] | [.mac, .from, .to] | join(",")')" "test-mac,personal,work" \
  "swaps carry the fleet name the Mac was read as"
assert_eq "$(printf '%s' "$o" | jq -r '[.hours[].cells[].usd] | add | round')" "36" "the weekday × hour grid holds all the work"
# s1's $24 message lands in the cell for its own local weekday and hour (k = local
# hour of the week counted from Thursday 00:00, as the app reads it).
TS=$((NOW - 3 * D)); Z=$(date -r "$TS" +%z); ZS=$(( (10#${Z:1:2} * 3600 + 10#${Z:3:2} * 60) * (${Z:0:1}1) ))
K=$(( ((TS / 3600 * 3600 + ZS) % 604800) / 3600 ))
assert_eq "$(printf '%s' "$o" | jq -r --argjson k "$K" '[.hours[].cells[] | select(.k == $k) | .usd] | add | round')" "24" "the work sits in its own hour-of-week cell"
assert_eq "$(( ((K / 24) + 3) % 7 )),$(( K % 24 ))" "$(( $(date -r "$TS" +%u) - 1 )),$(( 10#$(date -r "$TS" +%H) ))" \
  "that cell maps to the right weekday (Mon = 0) and hour"
# Old cache schemas must not silently hide newly collected provider history.
for field in claudeActivity grokQuota; do
  printf '%s' "$o" | jq --arg field "$field" '.days = 33 | del(.[$field])' > "$ST/cache/insights.33.json"
  stale="$("$SG" insights --days 33 --cached)"; stale_rc=$?
  assert_eq "$stale_rc|$(printf '%s' "$stale" | jq -r '.error')" "1|no-cache" "old cache without $field is rejected"
  rebuilt="$("$SG" insights --days 33)"
  assert_eq "$(printf '%s' "$rebuilt" | jq -r --arg field "$field" '.[$field] | type')" "array" "old cache without $field is refreshed"
  rm -f "$ST/cache/insights.33.json"
done
# A cache from before per-model splits is shown at once but never counts as fresh.
printf '%s' "$o" | jq '.days = 33 | .claudeActivity |= map(del(.models))' > "$ST/cache/insights.33.json"
assert_eq "$("$SG" insights --days 33 --cached | jq -r '.claudeActivity[0] | has("models")')" "false" "an old cache without model splits still shows at once"
assert_eq "$("$SG" insights --days 33 | jq -r '.claudeActivity[0] | has("models")')" "true" "an old cache without model splits is read again"
rm -f "$ST/cache/insights.33.json"
# cached: a second call within 10 min returns the same result without reading again
rm -f "$T/s2.jsonl"
assert_eq "$("$SG" insights --days 7 | jq -r '.totalUsd | round')" "36" "a fresh cache is reused"
assert_eq "$("$SG" insights --days 7 --fresh | jq -r '.totalUsd | round')" "36" "a log deleted since it was read still counts"
rm -rf "$ST/cache/spend" "$ST/cache/burn" "$ST/cache/logs2"   # nothing kept of it any more
assert_eq "$("$SG" insights --days 7 --fresh | jq -r '.totalUsd | round')" "34" "--fresh reads again inside the 10 minutes"
assert_eq "$("$SG" insights --days 9 | jq -r '.totalUsd | round')" "34" "a different range reads again"
# Work from before the first logged switch goes to the account that switch left.
msg s3 E $((NOW - 5 * D)) claude-sonnet-5-5 1000000 0 > "$T/s3.jsonl"
assert_eq "$("$SG" insights --days 6 | jq -r '.accounts[] | select(.alias == "personal") | .usd | round')" "12" "before the first switch: the account it left (10 + 2)"
assert_eq "$("$SG" insights --days 6 | jq -r '[.accounts[] | select(.alias == "unknown")] | length')" "0" "no unknown account"
# A fleet Mac that answered once and then doesn't: its last answer is used, marked.
mkdir -p "$HOME/bin2"; printf '#!/bin/bash\ncat >/dev/null; exit 255\n' > "$HOME/bin2/ssh"; chmod +x "$HOME/bin2/ssh"
jq -n '{hosts: [{name: "worker1"}]}' > "$ST/fleet.json"
mkdir -p "$ST/cache/insights-macs"
printf 'M\tw1\nT\t%s\nR\t%s\twork@example.com\tsx\topus\t5.00000\t1\nEND\n' "$((NOW - 3600))" "$((NOW - 7200))" > "$ST/cache/insights-macs/worker1.5.raw"
remote="$ST/cache/insights-macs/worker1.5.raw"
sed -i '' '$d' "$remote"
printf '%s' "$o" | jq -r '.codexQuota[] | select(.account=="work") | "Q\t" + (. + {account:"remote-work"} | tojson)' >> "$remote"
# Copy activity with the same hashed identity as the quota evidence on the remote Mac.
ident="$(printf '%s' "$o" | jq -r '.codexQuota[] | select(.account=="work") | .identity' | head -n 1)"
printf '%s' "$o" | jq -r --arg id "$ident" '.codexActivity[] | select(.session=="cx-session") | "A\t" + (. + {account:"remote-work",identity:$id} | tojson)' >> "$remote"
printf '%s' "$o" | jq -r '.grokQuota[] | "G\t" + tojson' >> "$remote"
echo END >> "$remote"
o="$(PATH="$HOME/bin2:$PATH" "$SG" insights --days 5)"
assert_eq "$(printf '%s' "$o" | jq '[.codexActivity[] | select(.session == "cx-session") | .tokens] | add')" "90" "mirrored Codex session hours are counted once across Macs and profile names"
assert_eq "$(printf '%s' "$o" | jq '.grokQuota | length')" "1" "mirrored Grok snapshot deduplicated across Macs"
assert_eq "$(printf '%s' "$o" | jq '[.codexQuota[] | select(.account != "primary")] | length')" "2" "deduplicate shared login and windows across Macs and profile names"
sed -i '' '$d' "$remote"
printf '%s' "$o" | jq -r '.codexQuota[] | select(.account != "primary" and .minutes == 300) | "Q\t" + (. + {identity:"different-identity"} | tojson)' >> "$remote"
printf '%s' "$o" | jq -r '.codexActivity[] | select(.session == "cx-session") | "A\t" + (. + {identity:"different-identity"} | tojson)' >> "$remote"
echo END >> "$remote"
distinct="$(PATH="$HOME/bin2:$PATH" "$SG" insights --days 5 --fresh)"
assert_eq "$(printf '%s' "$distinct" | jq '[.codexQuota[] | select(.account != "primary" and .minutes == 300)] | length')" "2" "different identities sharing a profile keep distinct quota rows"
assert_eq "$(printf '%s' "$distinct" | jq '[.codexActivity[] | select(.session == "cx-session") | .account] | unique | length')" "2" "different identities sharing a profile have distinct activity names"
assert_eq "$(printf '%s' "$o" | jq -r '.macs[] | select(.name == "worker1") | [.answered, (.readAt != null), (.usd | round)] | join(",")')" "false,true,5" \
  "a Mac that does not answer keeps its last numbers, marked with when they were read"
msg s5 G $((NOW - D)) claude-sonnet-5-5 1000000 0 > "$T/s5.jsonl"
# (This Mac's own read is kept 10 minutes, as burn's is: past that, it reads again.)
touch -t "$(date -r $(( $(date +%s) - 700 )) +%Y%m%d%H%M.%S)" "$ST/cache/insights-own.5.raw"
assert_eq "$(PATH="$HOME/bin2:$PATH" "$SG" insights --days 5 | jq -r '[.sessions[] | select(.session == "s5")] | length')" "1" \
  "an answer with a Mac missing is not reused: the next call reads again"
rm -f "$ST/fleet.json"
mkdir -p "$HOME/.claude/sessions"
printf '{"pid":1,"sessionId":"s4","name":"live name","status":"idle"}' > "$HOME/.claude/sessions/1.json"
assert_eq "$("$SG" insights --days 8 | jq -r '.sessions[] | select(.session == "s4") | .title')" "live name" "a session still open goes by its live name"
rm -f "$HOME/.claude/sessions/1.json"
nc="$("$SG" insights --days 33 --cached)"; ncrc=$?
assert_eq "$nc rc=$ncrc" '{"error":"no-cache"} rc=1' "--cached never reads the Macs when nothing is cached for that range"
"$SG" insights --days x >/dev/null 2>&1; assert_eq "$?" "2" "a bad --days is refused"
# A log that changed since it was priced is read again.
msg s4 H $((NOW - D / 3)) claude-sonnet-5-5 1000000 0 >> "$T/s4.jsonl"
assert_eq "$("$SG" insights --days 8 --fresh | jq -r '.sessions[] | select(.session == "s4") | .usd | round')" "2" "a changed log is priced again (from about 0 to 2 dollars)"
# A tab or line break in a /rename name becomes a space, not the end of the name.
{ printf '%s\n' '{"type":"custom-title","customTitle":"tab\there\nand more","sessionId":"s6"}'
  msg s6 I $((NOW - D)) claude-haiku-5-5 1000 0; } > "$T/s6.jsonl"
assert_eq "$("$SG" insights --days 8 --fresh | jq -r '.sessions[] | select(.session == "s6") | .title')" "tab here and more" "tabs and line breaks in a name"
# Logs spend priced before (it saves no name, and insights has no index yet) get their names.
SDIR="$ST/cache/spend"; rm -f "$SDIR"/index.tsv "$SDIR"/*.title
assert_eq "$("$SG" insights --days 8 --fresh | jq -r '[.sessions[] | select(.session == "s1" or .session == "s6") | .title] | sort | join("|")')" "Build the thing|tab here and more" \
  "logs priced by spend get their names on the first insights read"
# Another read holds the lock: this one gives up after the wait and leaves that lock alone.
mkdir "$ST/cache/insights.lock"
o="$(SWAP_INSIGHTS_LOCK_WAIT=2 "$SG" insights --days 8 --fresh)"
assert_eq "$(printf '%s' "$o" | jq -r '.macs[0].answered')|$([ -d "$ST/cache/insights.lock" ] && echo kept)" "false|kept" \
  "a held lock: this Mac shows as not answering and the other read's lock stays"
rmdir "$ST/cache/insights.lock"
# Cut off at the deadline on this Mac: the stopped read leaves no temp files or lock.
REALJQ="$(command -v jq)"; mkdir -p "$HOME/.local/bin" "$HOME/tmpx" "$HOME/.claude/sessions"
# (a slow step that shrugs off the stop signal for a few seconds, so the read itself
# is stopped mid-step instead of finishing normally once its children are gone)
printf '#!/bin/bash\ncase "$*" in *sessionId*) trap "" TERM; for _ in $(seq 25); do sleep 0.2; done;; esac\nexec %q "$@"\n' "$REALJQ" > "$HOME/.local/bin/jq"; chmod +x "$HOME/.local/bin/jq"
printf '{"pid":1,"sessionId":"s4","name":"slow","status":"idle"}' > "$HOME/.claude/sessions/1.json"
TMPDIR="$HOME/tmpx" SWAP_INSIGHTS_DEADLINE=2 "$SG" insights --days 8 --fresh >/dev/null 2>&1
sleep 6
assert_eq "$(ls -A "$HOME/tmpx" | wc -l | tr -d ' '),$(ls "$ST/cache/spend/" | grep -c 'tmp'),$([ -d "$ST/cache/insights.lock" ] && echo lock || echo free)" "0,0,free" \
  "a read stopped at the deadline cleans up its temp files and lock"
rm -f "$HOME/.local/bin/jq" "$HOME/.claude/sessions/1.json"
finish
