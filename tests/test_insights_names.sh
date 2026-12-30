#!/bin/bash
# insights: a Mac that logged its accounts before they had an alias (by the part of the
# address before the @) must not show up as extra, empty accounts.
. "$(dirname "$0")/lib.sh"
new_home
ST="$HOME/.claude-swap-backup"; NOW=$(date +%s)
echo '{"activeAccountNumber":1,"accounts":{
  "1":{"email":"Name@corp.example","alias":"name-corp"},
  "2":{"email":"solo@home.example","alias":"solo-home"},
  "3":{"email":"twin@a.example","alias":"twin-a"},
  "4":{"email":"twin@b.example","alias":"twin-b"},
  "5":{"email":"taken@x.example","alias":"first"},
  "6":{"email":"other@x.example","alias":"taken"}}}' > "$ST/sequence.json"
mkdir -p "$HOME/bin" "$ST/cache/insights-macs"
printf '#!/bin/bash\ncat >/dev/null; exit 255\n' > "$HOME/bin/ssh"; chmod +x "$HOME/bin/ssh"
echo '{"hosts":[{"name":"newmac"}]}' > "$ST/fleet.json"
row() { printf 'H\t'; jq -cn --arg ts "$(date -u -r $((NOW - $2)) +%Y-%m-%dT%H:%M:%SZ)" --arg a "$1" --argjson w "$3" '{ts:$ts, mac:"x", acct:$a, active:false, w:$w}'; }
{ printf 'M\tnewmac\nT\t%s\n' "$((NOW - 60))"
  row name 7300 10; row name-corp 60 20; row solo 7300 30; row twin 7300 40; row taken 7300 50; row stranger 7300 60
  printf 'H\t'; jq -cn --arg ts "$(date -u -r $((NOW - 7200)) +%Y-%m-%dT%H:%M:%SZ)" '{ts:$ts, mac:"x", ev:"swap", from:"name", to:"solo", by:"you"}'
  echo END; } > "$ST/cache/insights-macs/newmac.7.raw"
o="$(PATH="$HOME/bin:$PATH" "$SG" insights --days 7)"
names() { printf '%s' "$o" | jq -c '[.accounts[].alias] | sort'; }
assert_eq "$(names)" '["name-corp","solo-home","stranger","taken","twin"]' "names from before the alias go to their account; an unclear one stays as it is"
assert_eq "$(printf '%s' "$o" | jq -c '[.accounts[] | select(.alias == "name-corp") | .series[].w]')" '[10,20]' "and its readings join that account's line"
assert_eq "$(printf '%s' "$o" | jq -c '.swaps[0] | [.from, .to]')" '["name-corp","solo-home"]' "swaps too"
rm -rf "$HOME"
finish
