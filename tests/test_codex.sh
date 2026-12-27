#!/bin/bash
# Codex integration: usage from rollout logs, statusline line, readiness, handoff path, review wrapper.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 2
NOW=$(date +%s)
roll() { # roll <codex-home> <json-rate_limits>
  local d="$1/sessions/2026/10/09"; mkdir -p "$d"
  { echo '{"type":"session_meta","payload":{}}'
    printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","info":{},"rate_limits":%s}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2"
  } > "$d/rollout-2026-10-09T15-00-00-abc.jsonl"
}
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":18.0,\"window_minutes\":10080,\"resets_at\":$((NOW + 200000))},\"secondary\":{\"used_percent\":40.0,\"window_minutes\":300,\"resets_at\":$((NOW + 3600))},\"plan_type\":\"pro\",\"rate_limit_reached_type\":null}"
mkdir -p "$HOME/.codex-accounts"
roll "$HOME/.codex-accounts/work" "{\"primary\":{\"used_percent\":100.0,\"window_minutes\":10080,\"resets_at\":$((NOW + 90000))},\"secondary\":null,\"plan_type\":\"plus\",\"rate_limit_reached_type\":\"primary\"}"

u="$("$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq length)" "2" "one entry per Codex home with recent sessions"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | [.windows[].label] | join(",")')" "week,5h" "window labels from window_minutes"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .active')" "true" "primary is active without a marker"

out="$(echo '{"model":{"display_name":"M"},"context_window":{"used_percentage":1}}' | SWAP_NO_REFRESH=1 bash "$SL" | strip_ansi)"
assert_contains "$out" "↳ codex 5h 40% · week 18%" "statusline shows the primary Codex home, shortest window first like the Claude lines"
assert_contains "$out" "↳ codex-work week 100%" "and every other Codex account"
assert_contains "$out" "⚠ limit reached" "a reached limit is flagged"
assert_absent "$(echo '{"model":{"display_name":"M"}}' | SWAP_NO_REFRESH=1 SWAP_HIDE_CODEX=1 bash "$SL" | strip_ansi)" "codex" "SWAP_HIDE_CODEX hides it"

# Review fixes: newest log without limits is skipped; a home with only a 5h window
# doesn't hide the others; an inherited CODEX_HOME is not trusted.
d="$HOME/.codex/sessions/2026/10/09"; echo '{"type":"session_meta","payload":{}}' > "$d/rollout-2026-10-09T23-59-59-new.jsonl"
touch "$d/rollout-2026-10-09T23-59-59-new.jsonl"
assert_eq "$("$SG" codex-usage --refresh | jq -r '.[] | select(.name=="primary") | .windows[0].pct | floor')" "18" "a newer log with no limits yet is skipped"
roll "$HOME/.codex-accounts/fiveonly" "{\"primary\":{\"used_percent\":7.0,\"window_minutes\":300,\"resets_at\":$((NOW + 3000))},\"secondary\":null}"
"$SG" codex-usage --refresh >/dev/null
out="$(echo '{"model":{"display_name":"M"}}' | SWAP_NO_REFRESH=1 bash "$SL" | strip_ansi)"
assert_contains "$out" "↳ codex-fiveonly 5h 7%" "a Codex home with only a 5h window renders"
assert_contains "$out" "↳ codex 5h 40% · week 18%" "and does not hide the other homes"
rm -rf "$HOME/.codex-accounts/fiveonly"; "$SG" codex-usage --refresh >/dev/null

# Live usage: Codex's own server (app-server, account/rateLimits/read) wins over the logs,
# so a week that reset and was used up again shows its real figure, not 0%.
LIVE="$HOME/livebin"; mkdir -p "$LIVE"
cat > "$LIVE/codex" <<PY
#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get('id') == 1: print(json.dumps({'id': 1, 'result': {'userAgent': 'x'}}), flush=True)
    if m.get('id') == 2:
        print(json.dumps({'id': 2, 'result': {'rateLimits': {'primary': {'usedPercent': 93, 'windowDurationMins': 10080, 'resetsAt': $((NOW + 90000))}, 'secondary': None, 'planType': 'plus', 'rateLimitReachedType': None},
            'rateLimitResetCredits': {'availableCount': 2, 'credits': [{'status': 'redeemed', 'expiresAt': $((NOW + 10))}, {'status': 'available', 'expiresAt': $((NOW + 200000))}, {'status': 'available', 'expiresAt': $((NOW + 100000))}]}}}), flush=True)
PY
chmod +x "$LIVE/codex"
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(jq -sc '[.[] | select(.account == "primary" and .minutes == 10080 and .pct == 93)] | length' "$HOME/.claude-swap-backup/cache/codex-history/"*.jsonl)" "1" "live quota is retained for History"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | "\(.source) \(.windows[0].label) \(.windows[0].pct)"')" "live week 93" "live figures from Codex's server win over the logs"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .resetCoupons | "\(.left) \(.expiresAt)"')" "2 $((NOW + 100000))" "the reset coupons left, and when the first of them expires"
assert_eq "$(jq -sr '[.[] | select(.pct == 93)][0].r' "$HOME/.claude-swap-backup/cache/codex-history/"*.jsonl)" "$((NOW + 90000))" "the reading keeps its week's reset, to tell an early one"
out="$(echo '{"model":{"display_name":"M"}}' | SWAP_NO_REFRESH=1 bash "$SL" | strip_ansi)"
assert_contains "$out" "↳ codex week 93%" "the statusline shows the live figure"
assert_absent "$(printf '%s\n' "$out" | grep '↳ codex week')" " old)" "a live figure is never marked old"
# One failed live call: the last good reading stays, with its own time, not an older log
# line; and it is not logged for History a second time.
CXC="$HOME/.claude-swap-backup/cache/codex-usage.json"
seen="$(jq -r '.[] | select(.name=="primary") | .asOf' "$CXC")"
printf '#!/bin/bash\nexit 1\n' > "$LIVE/codex"
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | "\(.source) \(.windows[0].pct) \(.asOf) \(.active)"')" "live 93 $seen true" "a failed live call keeps the last good reading and its time"
assert_eq "$(jq -sc '[.[] | select(.account == "primary" and .pct == 93)] | length' "$HOME/.claude-swap-backup/cache/codex-history/"*.jsonl)" "1" "a kept reading is not a new one for History"
jq -c --argjson old "$((NOW - 86400))" 'map(if .name == "primary" then .asOf = $old else . end)' "$CXC" > "$CXC.t" && mv "$CXC.t" "$CXC"
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | "\(.source) \(.windows[0].pct | floor)"')" "log 18" "a log line newer than the last live reading wins"
# Read from the logs, it still says whose login it is (a hash; no network, no token).
CLAIMS="$(printf '{"https://api.openai.com/auth":{"chatgpt_user_id":"u1"}}' | base64 | tr -d '=\n' | tr '+/' '-_')"
printf '{"tokens":{"account_id":"a1","id_token":"h.%s.sig"}}' "$CLAIMS" > "$HOME/.codex/auth.json"
assert_eq "$("$SG" codex-usage --refresh | jq -r '.[] | select(.name=="primary") | "\(.source) \(.identity)"')" "log $(printf '["a1", "u1"]' | shasum -a 256 | cut -d' ' -f1)" "a reading from the logs carries the login's identity"
rm -f "$HOME/.codex/auth.json"
# At its limit Codex logs limits without any window: the last line with one counts.
roll "$HOME/.codex-accounts/capped" "{\"primary\":{\"used_percent\":99.0,\"window_minutes\":10080,\"resets_at\":$((NOW + 3000))},\"secondary\":null}"
printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":null,"secondary":null,"plan_type":null}}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  >> "$HOME/.codex-accounts/capped/sessions/2026/10/09/rollout-2026-10-09T15-00-00-abc.jsonl"
assert_eq "$("$SG" codex-usage --refresh | jq -r '.[] | select(.name=="capped") | .windows[0].pct | floor')" "99" "a log line with no window never blanks the account"
rm -rf "$HOME/.codex-accounts/capped"
assert_eq "$("$SG" codex-usage --refresh | jq -r '[.[].name] | index(["capped"])')" "null" "a Codex home that is gone is not kept"
rm -f "$CXC"
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .source')" "log" "no answer from the server: the logs are used"
# A notification before the reply, in the same write, is still read.
cat > "$LIVE/codex" <<PY
#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get('id') == 1: print(json.dumps({'id': 1, 'result': {'userAgent': 'x'}}), flush=True)
    if m.get('id') == 2:
        sys.stdout.write(json.dumps({'method': 'note'}) + "\\n" + json.dumps({'id': 2, 'result': {'rateLimits': {'primary': {'usedPercent': 41, 'windowDurationMins': 10080, 'resetsAt': $((NOW + 90000))}, 'secondary': None}}}) + "\\n"); sys.stdout.flush()
PY
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | "\(.source) \(.windows[0].pct)"')" "live 41" "a notification sharing the reply's write does not hide it"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | has("resetCoupons")')" "false" "a server that says nothing about coupons: nothing said"
# Not signed in: an error reply -> the logs.
rm -f "$CXC"
cat > "$LIVE/codex" <<'PY'
#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get('id') == 1: print(json.dumps({'id': 1, 'result': {'userAgent': 'x'}}), flush=True)
    if m.get('id') == 2: print(json.dumps({'id': 2, 'error': {'code': -32600, 'message': 'not logged in'}}), flush=True)
PY
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .source')" "log" "an error reply (not signed in): the logs are used"
# No windows in the answer (e.g. an API-key login): the logs, not an empty line.
cat > "$LIVE/codex" <<'PY'
#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get('id') == 1: print(json.dumps({'id': 1, 'result': {'userAgent': 'x'}}), flush=True)
    if m.get('id') == 2: print(json.dumps({'id': 2, 'result': {'rateLimits': {'primary': None, 'secondary': None}}}), flush=True)
PY
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .source')" "log" "an answer with no windows: the logs are used"
# A half line then a stall, ignoring TERM: back within the ceiling, nothing left running.
tag="ocx-hang-$$-$RANDOM"
cat > "$LIVE/codex" <<PY
#!/usr/bin/env python3
import signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
sys.argv[0] = "$tag"
sys.stdout.write('{"id": 1, "res'); sys.stdout.flush()
while True: time.sleep(1)  # $tag
PY
t0=$(date +%s)
u="$(PATH="$LIVE:$PATH" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
el=$(( $(date +%s) - t0 ))
assert_eq "$([ "$el" -le 13 ] && echo yes || echo "no ($el s)")" "yes" "a stalled Codex server costs at most the 10 s ceiling"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .source')" "log" "and the logs are used"
sleep 1
assert_eq "$(pgrep -f "$tag" | wc -l | tr -d ' ')" "0" "and no codex app-server is left running"
# On, but no codex anywhere: the logs.
u="$(PATH="/usr/bin:/bin:$(dirname "$(command -v jq)")" OVERCLAUDE_CODEX_LIVE=on "$SG" codex-usage --refresh)"
assert_eq "$(printf '%s' "$u" | jq -r '.[] | select(.name=="primary") | .source')" "log" "no codex on PATH: the logs are used"
"$SG" codex-usage --refresh >/dev/null

echo work > "$HOME/.codex-accounts/.active"
assert_eq "$(CODEX_HOME="$HOME/.codex" "$SG" path codex-handoff --cwd /tmp/x | grep -c codex-accounts/work)" "1" "an inherited CODEX_HOME is ignored; codex-swap's marker wins"
assert_eq "$("$SG" path codex-handoff --cwd /tmp/x)" "$HOME/.codex-accounts/work/overcodex/handoff-pending-$(printf '%s' /tmp/x | shasum -a 256 | cut -c1-12).md" \
  "codex-handoff path follows the active Codex account (overcodex's hash convention)"

STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/codex" <<'EOF'
#!/bin/bash
# stub: record args + CODEX_HOME; write the -o file; optional slow mode for the timeout test
if [ "$1 $2" = "login status" ]; then [ -z "${STUB_LOGIN_FAIL:-}" ]; exit $?; fi
if [ "$1 $2" = "mcp list" ]; then
  [ -n "${STUB_MCP_FAIL:-}" ] && exit 1
  def='[{"name":"playwright"},{"name":"refero"}]'; printf '%s\n' "${STUB_MCP-$def}"; exit 0
fi
if [ "$1 $2" = "features list" ]; then [ -n "${STUB_FEAT_FAIL:-}" ] && exit 1; printf 'plugins  stable  true\napps  stable  true\nhooks  stable  true\n'; exit 0; fi
echo "CODEX_HOME=$CODEX_HOME $*" >> "$HOME/codex-calls"
[ -n "${STUB_SLOW:-}" ] && { sleep 5 & wait; }
out=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
stdin=""; [ -t 0 ] || stdin="$(cat)"
printf '%s\n' "${STUB_REPLY:-BUG: add() subtracts}${stdin:+ (saw stdin)}" > "$out"
EOF
chmod +x "$STUB/codex"; export PATH="$STUB:$PATH"

r="$("$SG" codex-ready)"
assert_eq "$(printf '%s' "$r" | jq -r .ready)" "false" "not ready: overcodex hook missing in that home"
mkdir -p "$HOME/.codex-accounts/work/hooks"; touch "$HOME/.codex-accounts/work/hooks/overcodex-handoff-inject.sh"
assert_contains "$("$SG" codex-ready | jq -r .detail)" "at its week limit" "not ready: that Codex account is exhausted"
echo primary > "$HOME/.codex-accounts/.active"; mkdir -p "$HOME/.codex/hooks"; touch "$HOME/.codex/hooks/overcodex-handoff-inject.sh"
assert_eq "$("$SG" codex-ready | jq -r .ready)" "true" "ready: CLI + hook + room"
# A reached indicator applies to its own window, not the other window's reset.
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":100,\"window_minutes\":10080,\"resets_at\":$((NOW - 1))},\"secondary\":{\"used_percent\":10,\"window_minutes\":300,\"resets_at\":$((NOW + 3600))},\"rate_limit_reached_type\":\"primary\"}"
assert_eq "$("$SG" codex-ready | jq -r .ready)" true "expired primary indicator does not borrow secondary reset"
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":10,\"window_minutes\":10080,\"resets_at\":$((NOW + 3600))},\"secondary\":{\"used_percent\":100,\"window_minutes\":300,\"resets_at\":$((NOW - 1))},\"rate_limit_reached_type\":\"secondary\"}"
assert_eq "$("$SG" codex-ready | jq -r .ready)" true "expired secondary indicator does not borrow primary reset"
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":100,\"window_minutes\":10080,\"resets_at\":$((NOW - 1))},\"secondary\":{\"used_percent\":100,\"window_minutes\":300,\"resets_at\":$((NOW + 3600))},\"rate_limit_reached_type\":\"primary\"}"
assert_eq "$("$SG" codex-ready | jq -r .ready)" false "other unexpired 100% window blocks"
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":18,\"window_minutes\":10080,\"resets_at\":$((NOW + 200000))}}"
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":\"10\",\"window_minutes\":300,\"resets_at\":$((NOW + 3600))},\"rate_limit_reached_type\":\"none\"}"
assert_eq "$("$SG" codex-ready | jq -r .ready)" true "invalid string percent and none marker do not imply exhaustion"
assert_eq "$("$SG" codex-ready | jq -r .limitsKnown)" false "invalid percent is unknown"
roll "$HOME/.codex" "{\"primary\":{\"used_percent\":{},\"window_minutes\":300,\"resets_at\":$((NOW + 3600))},\"rate_limit_reached_type\":\"future_kind\"}"
assert_eq "$("$SG" codex-ready | jq -r .ready)" true "invalid object percent and unknown marker do not imply exhaustion"
assert_eq "$("$SG" codex-ready | jq -r .limitReached)" future_kind "unknown indicator is exposed"
p="$("$SG" path codex-handoff)"; echo x > "$p"
assert_eq "$("$SG" codex-ready | jq -r '.pending.path')" "$p" "codex-ready reports a pending Codex package (overwrite guard)"
rm -f "$p"

o="$("$SG" codex-review --dir "$HOME" --effort low "Is add correct?")"
assert_eq "$(printf '%s' "$o" | jq -r .message)" "BUG: add() subtracts" "codex-review returns Codex's final message"
c="$(tail -n 1 "$HOME/codex-calls")"
assert_contains "$c" "exec -s read-only --ephemeral" "runs read-only and ephemeral"
assert_contains "$c" "model_reasoning_effort=\"low\"" "passes effort as a config override"
assert_contains "$c" "CODEX_HOME=$HOME/.codex " "on the active Codex account"
o="$(printf 'diff --git a b' | "$SG" codex-review --stdin --dir "$HOME" "Check this diff")"
assert_contains "$(printf '%s' "$o" | jq -r .message)" "(saw stdin)" "--stdin pipes input to Codex"
o="$("$SG" codex-review --dir "$HOME" "no stdin read" < /dev/null)"
assert_absent "$(printf '%s' "$o" | jq -r .message)" "(saw stdin)" "without --stdin nothing is read from stdin"
o="$(STUB_REPLY='{"verdict":"REFUTE","confidence":0.8,"evidence":"x"}' "$SG" codex-review --dir "$HOME" "j")"
assert_eq "$(printf '%s' "$o" | jq -r .json.verdict)" "REFUTE" "JSON answers are parsed into .json"
o="$(STUB_SLOW=1 "$SG" codex-review --timeout 1 --dir "$HOME" "slow")"
assert_eq "$(printf '%s' "$o" | jq -r .error)" "timeout" "a hung Codex run times out"
sleep 1
assert_eq "$(pgrep -f "$STUB/codex" | wc -l | tr -d ' ')" "0" "and leaves no Codex process behind (whole process group killed)"
"$SG" codex-review --dir "$HOME" "--dangerously-bypass-approvals-and-sandbox" >/dev/null
assert_contains "$(tail -n 1 "$HOME/codex-calls")" "-s read-only --ephemeral --skip-git-repo-check --color never -C $HOME -o" "flags come first"
assert_contains "$(tail -n 1 "$HOME/codex-calls")" " -- --dangerously-bypass" "a prompt starting with - is passed after --, never as a flag"
# Reviews only read code: every MCP server is switched off by name, plus plugins and
# connectors this Codex knows about; unknown feature names are never passed.
"$SG" codex-review --dir "$HOME" "lock" >/dev/null
c="$(tail -n 1 "$HOME/codex-calls")"
assert_contains "$c" "-c mcp_servers.playwright.enabled=false -c mcp_servers.refero.enabled=false" "each MCP server is switched off"
assert_contains "$c" "--disable plugins --disable apps" "plugins and connectors are switched off"
assert_absent "$c" "--disable computer_use" "features this Codex doesn't list are not passed"
n0="$(wc -l < "$HOME/codex-calls")"
assert_eq "$(STUB_MCP_FAIL=1 "$SG" codex-review --dir "$HOME" "x" | jq -r .error)" "mcp-lock-failed" "fails closed when the MCP list can't be read"
assert_eq "$(STUB_MCP='[{"name":"a.b"}]' "$SG" codex-review --dir "$HOME" "x" | jq -r .error)" "mcp-lock-failed" "fails closed on a name that isn't a safe config key"
assert_eq "$(STUB_FEAT_FAIL=1 "$SG" codex-review --dir "$HOME" "x" | jq -r .error)" "mcp-lock-failed" "fails closed when the feature list can't be read"
# Look for the leaked file by its content: counting the shared temp dir raced other
# processes, and macOS mktemp ignores TMPDIR, so a private TMPDIR can't catch it.
mark="stdin-leak-check-$$-$RANDOM"
printf '%s' "$mark" | STUB_MCP_FAIL=1 "$SG" codex-review --stdin --dir "$HOME" "x" >/dev/null
leaks=0
for d in "${TMPDIR:-/tmp}" "$(dirname "$(mktemp -u)")"; do
  for f in "$d"/*; do [ -f "$f" ] && grep -qF "$mark" "$f" 2>/dev/null && leaks=$((leaks + 1)); done
done
assert_eq "$leaks" "0" "a refused review leaves no stdin temp file behind"
assert_eq "$(wc -l < "$HOME/codex-calls")" "$n0" "and Codex is never started in any of these cases"
assert_eq "$(STUB_MCP='[]' "$SG" codex-review --dir "$HOME" "x" | jq -r .ok)" "true" "no MCP servers configured is fine"
assert_eq "$("$SG" codex-review --timeout 0 "x" | jq -r .error)" "bad-timeout" "--timeout 0 (no timeout) is refused"
assert_eq "$("$SG" codex-review --effort extreme "x" | jq -r .error)" "bad-effort" "unknown effort refused"

rm -rf "$HOME"
finish
