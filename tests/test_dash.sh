#!/bin/bash
# swap-guard dash: the terminal view of fleet status, in % used with bars, the
# run-out / reset note, the Macs on each account, a login to renew, Codex, and
# each Mac's sessions. Fed a saved fleet-status JSON (--from), so no SSH runs.
. "$(dirname "$0")/lib.sh"
new_home

NOW=$(date +%s)
F="$HOME/fleet.json"
cat > "$F" <<JSON
{"schema":2,"checkedAt":$NOW,
 "usage":[
  {"alias":"work","email":"work@example.com","sevenDay":{"pct":96,"resetsAt":"2030-01-01T00:00:00Z","willLastToReset":false,"projectedExhaustionAt":"2029-12-31T00:00:00Z"},"fable":{"pct":40},"activeOn":["laptop"]},
  {"alias":"personal","email":"personal@example.com","sevenDay":{"pct":100,"resetsAt":"2030-01-02T00:00:00Z","willLastToReset":false}},
  {"alias":"extra","email":"extra@example.com","sevenDay":{"pct":12.4,"resetsAt":"2030-01-03T00:00:00Z","willLastToReset":true},"activeOn":["hub"]},
  {"alias":"grok","kind":"grok","sevenDay":{"pct":0,"resetsAt":null},"usageAgeSeconds":7200},
  {"alias":"codex","kind":"codex","windows":[{"pct":30,"resetsAt":1893456000,"label":"week"},{"pct":55,"resetsAt":1893456000,"label":"5h"}]}],
 "macs":[
  {"name":"this Mac","macName":"laptop","self":true,"online":true,"kit":"1.12.0","sessions":2,"busy":1,"activeAlias":"work",
   "accounts":[{"email":"work@example.com","alias":"work","active":true,"status":"ok"}],
   "sessionList":[{"cwd":"~/code/myproject","name":"Billing fix","status":"busy","ctxPct":41.6},{"cwd":"~","status":"idle"}]},
  {"name":"hub","online":true,"kit":"1.12.0","sessions":0,"busy":0,"activeAlias":"extra","dataAgeSec":900,
   "accounts":[{"email":"extra@example.com","alias":"extra","active":true,"status":"ok"},{"email":"work@example.com","alias":"work","status":"relogin_required"}]},
  {"name":"mini","online":false}]}
JSON

out="$("$SG" dash --from "$F")"; rc=$?
assert_eq "$rc" "0" "dash exits 0 on a saved status"
line() { printf '%s\n' "$out" | grep -E "^  $1 " | head -1; }
assert_contains "$(line work)" "███████████████████░  96%" "work: a 20-step bar filled to used, and % used"
assert_contains "$(line work)" "Fable  40%" "Fable % used"
assert_contains "$(line work)" "OUT " "an account in use that won't last says when it runs out"
assert_contains "$(line work)" "← laptop" "and which Macs are on it"
assert_contains "$(line work)" "⚠ sign in again on hub" "a dead login on another Mac is flagged"
assert_contains "$(line personal)" "100%" "a full account shows 100% used"
assert_contains "$(line personal)" "used up, back" "and when it's back"
assert_contains "$(line extra)" " 12%" "rounded % used"
assert_contains "$(line extra)" "resets " "an account that lasts shows its reset"
assert_contains "$(line grok)" "  0%" "Grok displays zero used"
assert_contains "$(line grok)" "120m old" "Grok stale snapshot is marked"
assert_contains "$(line codex)" " 55%" "Codex shows its fullest window as used"
assert_contains "$(line codex)" "(5h)" "named"
assert_contains "$out" "laptop     on work" "this Mac by its own name, with its account"
assert_contains "$out" "● Billing fix" "busy session shown by its name"
assert_contains "$out" "ctx 42%" "and its context"
assert_contains "$out" "data 15 min old" "old data is marked"
assert_contains "$out" "mini       not answering" "an offline Mac"

# Early resets this week, and Codex's reset coupons not used yet.
jq '.usage[0].earlyReset = {at: 1893000000, from: 100, back: 100, kind: "coupon"} | .usage[2].earlyReset = {at: 1893000000, from: 86, back: 43, kind: "fable"}
  | (.usage[] | select(.alias == "codex")).resetCoupons = {left: 1, expiresAt: 1893456000}' "$F" > "$HOME/coupon.json"
full="$out"; out="$("$SG" dash --from "$HOME/coupon.json")"
assert_contains "$(line work)" " · reset coupon $(date -r 1893000000 "+%a %H:%M") (+100%)" "a reset coupon used this week, and what it gave back"
assert_contains "$(line extra)" " · Fable reset $(date -r 1893000000 "+%a %H:%M") (+43%)" "a Fable reset by its own name"
assert_contains "$(line codex)" " · 1 reset coupon left, until " "the Codex coupon left and its date"
assert_absent "$full" "coupon" "nothing about coupons when there are none"

# The primary Codex account is shown under the name set in the Huddle app, and a
# named profile without its doubled prefix (codex-codex-team → codex-team).
jq '.usage += [{"alias":"codex-codex-team","kind":"codex","windows":[{"pct":10,"resetsAt":1893456000,"label":"week"}]}]' "$F" > "$HOME/named.json"
out="$(OVERCLAUDE_CODEX_PRIMARY_NAME=codex-hello "$SG" dash --from "$HOME/named.json")"
assert_contains "$(line codex-hello)" " 55%" "the primary Codex account under its Huddle name"
assert_contains "$(line codex-team)" " 10%" "a named profile without the doubled prefix"
assert_absent "$out" "codex-codex-" "no doubled prefix anywhere"
out="$(OVERCLAUDE_CODEX_PRIMARY_NAME="Team Codex" "$SG" dash --from "$HOME/named.json")"
assert_contains "$(line 'Team Codex')" " 55%" "any name the app accepts shows the same here"

printf '{"error":"x"}' > "$HOME/bad.json"
"$SG" dash --from "$HOME/bad.json" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "no fleet status: exit 1"
"$SG" dash --bogus >/dev/null 2>&1; rc=$?
assert_eq "$rc" "2" "unknown option: usage, exit 2"
finish
