#!/bin/bash
# fleet outlook: when each account runs out, from the last 72 h of usage-history and
# a 7-day simulation of the whole fleet (instant swap moves on to the most room).
. "$(dirname "$0")/lib.sh"
new_home
H="$HOME/.claude-swap-backup/usage-history.jsonl"
NOW=$(date +%s)
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
# hist <acct> <from-hours-ago> <to-hours-ago> <start %> <% per hour> <reset epoch>
hist() {
  local a="$1" h="$2" w="$4"
  while [ "$h" -ge "$3" ]; do
    printf '{"ts":"%s","mac":"testmac","acct":"%s","active":true,"w":%s,"resetsAt":"%s"}\n' \
      "$(iso $((NOW - h * 3600)))" "$a" "$w" "$(iso "$6" | sed 's/Z$/.123456+00:00/')" >> "$H"
    h=$((h - 1)); w=$((w + $5))
  done
}
# usage <A pct> <A reset> <B pct> <B reset>: A in use on this Mac, B idle
usage() {
  jq -cn --argjson ap "$1" --arg ar "$(iso "$2")" --argjson bp "$3" --arg br "$(iso "$4")" '{usage: [
    {alias: "acc-a", email: "a@example.com", activeOn: ["this Mac"],
     sevenDay: {pct: $ap, resetsAt: $ar, projectedExhaustionAt: "2030-01-01T00:00:00Z", willLastToReset: true}},
    {alias: "acc-b", email: "b@example.com", activeOn: [], sevenDay: {pct: $bp, resetsAt: $br}},
    {alias: "codex", kind: "codex", windows: [{pct: 5, resetsAt: 0, label: "week"}]}]}'
}
near() { # near <value> <target> <tolerance> <label>
  if [ -n "$1" ] && [ "$1" != null ] && [ $(( $1 > $2 ? $1 - $2 : $2 - $1 )) -le "$3" ]; then pass; else fail "$4" "$1 (wanted about $2)"; fi
}
ep() { printf '%s' "$1" | jq -r "$2"' | if . == null then null else (sub("Z$"; "Z") | fromdateiso8601) end'; }
RA=$((NOW + 100 * 3600)); RB=$((NOW + 30 * 3600))

T_NAME="no history"
o="$(usage 70 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.method)" "linear" "without history it keeps cswap's projection"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay.projectedExhaustionAt')" "2030-01-01T00:00:00Z" "and leaves the accounts as they were"

T_NAME="too little history"
hist acc-a 8 0 62 1 "$RA"
o="$(usage 70 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.method)" "linear" "under 12 h of history is not enough"

T_NAME="fleet pace"
: > "$H"
hist acc-a 72 0 0 1 "$RA"          # 1% an hour for the last 72 h, 72% now
o="$(usage 72 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.method)" "fleet" "72 h of history: the fleet outlook"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.fleetPerHour)" "1" "the fleet's pace: 1% an hour"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.inUsePerHour)" "1" "and 1% an hour while in use"
assert_eq "$(printf '%s' "$o" | jq -r '.outlook.streams | join(",")')" "acc-a" "the account a Mac is on draws"
near "$(ep "$o" '.usage[0].sevenDay.projectedExhaustionAt')" $((NOW + 28 * 3600)) 1800 "acc-a runs out when its 28% room is gone, before its reset"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay.willLastToReset')" "false" "so it won't last"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay.linearExhaustionAt')" "2030-01-01T00:00:00Z" "cswap's own projection is kept beside it"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay.hoursLeft')" "28" "hours of use left: room / in-use pace"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[1].sevenDay.willLastToReset')" "true" "acc-b resets (30 h) before the Mac reaches it: it lasts"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[1].sevenDay | has("projectedExhaustionAt")')" "false" "and has no run-out time"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[1].sevenDay.hoursLeft')" "80" "an idle account's hours left count too"
assert_eq "$(printf '%s' "$o" | jq -r '.outlook | has("lastsUntil")')" "false" "the fleet never runs dry"
assert_eq "$(printf '%s' "$o" | jq -c '.usage[2]')" '{"alias":"codex","kind":"codex","windows":[{"pct":5,"resetsAt":0,"label":"week"}]}' "Codex is left alone"

T_NAME="instant swap moves on"
RB2=$((NOW + 150 * 3600))
o="$(usage 72 "$RA" 90 "$RB2" | "$SG" fleet outlook)"
near "$(ep "$o" '.usage[0].sevenDay.projectedExhaustionAt')" $((NOW + 28 * 3600)) 1800 "acc-a runs out first"
near "$(ep "$o" '.usage[1].sevenDay.projectedExhaustionAt')" $((NOW + 38 * 3600)) 1800 "then the Mac moves to acc-b, whose 10% lasts 10 h"
near "$(printf '%s' "$o" | jq -r '.outlook.lastsUntil')" $((NOW + 38 * 3600)) 1800 "then it has nowhere to go: the fleet runs dry"

T_NAME="used up"
o="$(usage 100 "$RA" 20 "$RB" | "$SG" fleet outlook)"
near "$(ep "$o" '.usage[0].sevenDay.projectedExhaustionAt')" "$NOW" 120 "a used-up account is out now"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay.hoursLeft')" "0" "with no hours left"

T_NAME="new week"
: > "$H"
OLD=$((NOW - 10 * 3600)); hist acc-a 72 11 30 1 "$OLD"   # last week: 30% -> 91%, reset 10 h ago
hist acc-a 10 0 1 1 "$RA"                                  # this week: 1% -> 11%
o="$(usage 11 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.fleetPerHour)" "1" "a reset counts as a new week from 0, not a drop"

T_NAME="no Mac on any account"
o="$(usage 72 "$RA" 20 "$RB" | jq -c '.usage[0].activeOn = []' | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r '.outlook.streams | join(",")')" "acc-b" "the pace still draws, from the account with the most room"

T_NAME="stale reading after a reset"
: > "$H"
hist acc-a 72 0 0 1 "$RA"
OLD=$((NOW - 5 * 3600))
for h in 4 3; do   # cswap's last good reading, served after its own reset: still 91%, old reset
  printf '{"ts":"%s","mac":"testmac","acct":"acc-b","active":false,"w":91,"resetsAt":"%s"}\n' "$(iso $((NOW - h * 3600)))" "$(iso "$OLD")" >> "$H"
done
o="$(usage 72 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.fleetPerHour)" "1" "a stale reading after its reset is not new use"

T_NAME="two Macs, two accounts"
o="$(jq -cn --arg ra "$(iso "$RA")" --arg rb "$(iso $((NOW + 150 * 3600)))" --arg rc "$(iso $((NOW + 30 * 3600)))" '{usage: [
  {alias: "acc-a", activeOn: ["this Mac"], sevenDay: {pct: 90, resetsAt: $ra}},
  {alias: "acc-b", activeOn: ["studio"], sevenDay: {pct: 10, resetsAt: $rb}},
  {alias: "acc-c", activeOn: [], sevenDay: {pct: 100, resetsAt: $rc}}]}' | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r '.outlook.streams | length')" "2" "each Mac draws its own share"
assert_eq "$(printf '%s' "$o" | jq -r '.outlook | has("lastsUntil")')" "false" "a Mac whose account runs out joins the other Mac on the one with room: no false 'all used up'"
near "$(ep "$o" '.usage[0].sevenDay.projectedExhaustionAt')" $((NOW + 20 * 3600)) 1800 "acc-a's 10% at half the pace: 20 h"

T_NAME="two Macs on one account"
o="$(usage 72 "$RA" 20 "$RB" | jq -c '.usage[0].activeOn = ["this Mac", "studio"]' | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r '.outlook.streams | join(",")')" "acc-a,acc-a" "two Macs on one account draw it twice"

T_NAME="a reset coupon"
# acc-a: 1% an hour, 60% -> 91% in the week, a coupon 40 h ago (same reset), 1% -> 41%.
: > "$H"
hist acc-a 72 41 60 1 "$RA"
hist acc-a 40 0 1 1 "$RA"
o="$(usage 41 "$RA" 20 "$RB" | jq -c '.usage[0].sevenDay += {expectedPct: 40.5, aheadOfPace: false}' | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.fleetPerHour)" "1" "the pace goes on through the coupon"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].earlyReset | "\(.kind) \(.from) \(.back)"')" "coupon 91 91" "the account says a coupon was used, and what it gave back"
near "$(printf '%s' "$o" | jq -r '.usage[0].earlyReset.at')" $((NOW - 40 * 3600)) 60 "and when"
near "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay.expectedPct | round')" 29 1 "the even pace runs from the coupon to the reset: 40 of 140 h"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[1] | has("earlyReset")')" "false" "the other account has none"
near "$(ep "$o" '.usage[0].sevenDay.projectedExhaustionAt')" $((NOW + 59 * 3600)) 1800 "its room is what is left since the coupon"
: > "$H"
hist acc-a 72 11 38 1 "$RA"
hist acc-a 10 0 0 1 "$RA"
o="$(usage 10 "$RA" 20 "$RB" | jq -c '.usage[0].sevenDay += {expectedPct: 40.5, aheadOfPace: false}' | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0].sevenDay | has("expectedPct")')" "false" "no even pace in the first day after it, as in a new week"

T_NAME="a Fable reset"
: > "$H"
hist acc-a 72 11 38 1 "$RA"
hist acc-a 10 0 60 1 "$RA"          # 99% -> 60%: a Fable reset
o="$(usage 70 "$RA" 20 "$RB" | jq -c '.usage[0].sevenDay += {expectedPct: 40.5, aheadOfPace: true}' | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r '.usage[0] | "\(.earlyReset.kind) \(.earlyReset.back) \(.sevenDay.expectedPct)"')" "fable 39 40.5" "only its part came back, and the even pace stays the week's"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.fleetPerHour)" "0.99" "the part it kept is not counted as new use"

T_NAME="broken line first"
: > "$H"
printf '{"ts":"2026-12-1\n' >> "$H"
hist acc-a 72 0 0 1 "$RA"
o="$(usage 72 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.method)" "fleet" "a broken line does not hide the rows after it"

T_NAME="junk history"
printf 'not json\n{"ts":"2026-01-01T00:00:00Z","ev":"swap"}\n{"acct":"x","w":"high"}\n' >> "$H"
o="$(usage 72 "$RA" 20 "$RB" | "$SG" fleet outlook)"
assert_eq "$(printf '%s' "$o" | jq -r .outlook.method)" "fleet" "broken rows and switch events are skipped"
finish
