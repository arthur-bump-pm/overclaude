#!/bin/bash
# Regression A2: two cswap slots may share an email (a personal plan and a Team org;
# cswap keys a slot on email + organization). Each is its own account everywhere:
#  - usage history keeps one dedup state per account (no ping-pong rows every tick),
#    and still reads the state an older kit wrote (keyed by email alone);
#  - fleet status reads, merges and targets each one on its own (usage, room, login
#    end dates, best target); a reading without the organization (an older report)
#    joins its email's account only when that email has just one.
. "$(dirname "$0")/lib.sh"
new_home
B="$HOME/.claude-swap-backup"; H="$B/usage-history.jsonl"; NOW=$(date +%s)
cat > "$B/sequence.json" <<'J'
{"activeAccountNumber": 1, "sequence": [1, 2],
 "accounts": {"1": {"email": "me@example.com", "alias": "mine", "organizationUuid": ""},
              "2": {"email": "me@example.com", "alias": "team", "organizationUuid": "org-team"}}}
J
iso() { date -u -r $(( NOW + $1 )) '+%Y-%m-%dT%H:%M:%SZ'; }
ROW() { # ROW <n> <org> <alias> <active> <week%> <willLast> [extra json]
  printf '{"number":%s,"email":"me@example.com","organizationUuid":"%s","organizationName":"%s","alias":"%s","active":%s,"usageStatus":"ok","usage":{"sevenDay":{"pct":%s,"resetsAt":"%s","willLastToReset":%s}},"usageFetchedAt":"%s"%s}' \
    "$1" "$2" "$([ -n "$2" ] && echo Acme)" "$3" "$4" "$5" "$(iso $(( 86400 + $1 * 3600 )))" "$6" "$(iso -30)" "${7:-}"; }
LIST="{\"accounts\":[$(ROW 1 '' mine true 90 false),$(ROW 2 org-team team false 20 true)]}"
STUB="$HOME/stubbin"; mkdir -p "$STUB"
printf '#!/bin/bash\n[ "$1 $2" = "list --json" ] && printf "%%s\\n" "$STUB_LIST"\nexit 0\n' > "$STUB/cswap"
printf '#!/bin/bash\nexit 255\n' > "$STUB/ssh"
chmod +x "$STUB/cswap" "$STUB/ssh"
export PATH="$STUB:$PATH" STUB_LIST="$LIST" SWAP_GUARD_NO_LAUNCHCTL=1
rec() { bash -c '. "$1"; _usage_history_record "$2"' _ "$SG" "$STUB_LIST"; }
rows() { [ -f "$H" ] && wc -l < "$H" | tr -d ' ' || echo 0; }

# --- usage history ------------------------------------------------------------
# An older kit's state: keyed by the email alone, for the personal slot's last row.
printf '{"me@example.com":{"key":"90|null|true|ok","at":%s}}\n' "$NOW" > "$B/cache/usage-history-state.json"
rec
assert_eq "$(jq -r '.acct' "$H" 2>/dev/null | tr '\n' ' ')" "team " "after an upgrade only the account without a state yet gets a row"
rec; rec
assert_eq "$(rows)" "1" "unchanged usage: no new rows on later ticks (no ping-pong between the two)"
STUB_LIST="{\"accounts\":[$(ROW 1 '' mine true 91 false),$(ROW 2 org-team team false 20 true)]}" rec
assert_eq "$(tail -n 1 "$H" | jq -r '"\(.acct) \(.w)"'),$(rows)" "mine 91,2" "a change on one adds a row for that one only"

# --- fleet status ---------------------------------------------------------------
printf '{"checkedAt":%s,"accounts":[{"slot":"1","email":"me@example.com","endsAt":%s},{"slot":"2","email":"me@example.com","endsAt":%s}]}\n' \
  "$NOW" "$(( NOW + 3600 ))" "$(( NOW + 900000 ))" > "$B/cache/logins.json"
printf '{"hosts":[]}\n' > "$B/fleet.json"
st="$("$SG" fleet status)"
assert_eq "$(printf '%s' "$st" | jq -c '[.usage[] | select(.kind == null) | [.alias, .room]] | sort')" '[["mine",10],["team",80]]' \
  "each slot is its own account, with its own room"
assert_eq "$(printf '%s' "$st" | jq -r '.macs[0].bestTarget')" "team" "the best target is the slot with room"
d1="$(printf '%s' "$st" | jq -r '.macs[0].accounts[] | select(.alias == "team") | .loginExpiresAt')"
assert_eq "$(jq -rn --arg d "$d1" '$d | sub("\\.[0-9]+"; "") | fromdateiso8601')" "$(( NOW + 900000 ))" "the Team slot's end date is its own, not the other's"

# A remote whose reading has no organization: with two accounts on that email it
# overwrites neither; with one, it still joins it.
fu() { bash -c '. "$1"; printf "%s" "$2" | _fleet_usage' _ "$SG" "$1"; }
F="$(jq -cn --argjson n "$NOW" '{checkedAt:$n, macs:[
  {name:"this Mac", self:true, online:true, accounts:[
    {email:"me@example.com", organizationUuid:"", alias:"mine", active:true, status:"ok", sevenDay:{pct:90}, usageAgeSeconds:60},
    {email:"me@example.com", organizationUuid:"org-team", alias:"team", active:false, status:"ok", sevenDay:{pct:20, willLastToReset:true}, usageAgeSeconds:60}]},
  {name:"old", online:true, accounts:[{email:"me@example.com", alias:"mine", active:true, status:"ok", sevenDay:{pct:55}, usageAgeSeconds:1}]}]}')"
assert_eq "$(fu "$F" | jq -c '[.usage[] | select(.kind == null) | [.alias, .room]] | sort')" '[["mine",10],["team",80]]' \
  "an org-less reading of a shared email overwrites neither account"
F1="$(printf '%s' "$F" | jq -c '.macs[0].accounts |= .[0:1] | .macs[1].accounts[0].sevenDay.pct = 50 | .macs[0].accounts[0].usageAgeSeconds = 99999')"
assert_eq "$(fu "$F1" | jq -c '[.usage[] | select(.kind == null) | [.alias, .room, .activeOn]]')" '[["mine",50,["this Mac","old"]]]' \
  "with one account on that email it still joins it (older kits keep working)"
rm -rf "$HOME"
finish
