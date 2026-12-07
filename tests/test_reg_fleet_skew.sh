#!/bin/bash
# Regression F2: an offline Mac's "last read X ago" is on the hub's clock. Its last
# read time (readAt) was the remote's own clock, so the clock skew recorded with that
# read (clockSkewSec = hub now − remote now) is applied, and carried to the next
# offline poll too.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
STUB="$HOME/stubbin"; mkdir -p "$STUB"
printf '#!/bin/bash\nexit 255\n' > "$STUB/ssh"
printf '#!/bin/bash\n[ "$1 $2" = "list --json" ] && echo %q\n' '{"accounts":[]}' > "$STUB/cswap"
chmod +x "$STUB/ssh" "$STUB/cswap"
export PATH="$STUB:$PATH"
B="$HOME/.claude-swap-backup"; NOW=$(date +%s)
printf '{"hosts":[{"name":"fast"},{"name":"slow"}]}\n' > "$B/fleet.json"
# fast: its clock runs 10 min ahead, last read 60 s ago; slow: 10 min behind, 60 s ago.
jq -cn --argjson n "$NOW" '{checkedAt:($n - 60), macs:[
  {name:"fast", online:true, readAt:($n - 60 + 600), reportedAt:($n - 60 + 600), clockSkewSec:-600, accounts:[]},
  {name:"slow", online:true, readAt:($n - 60 - 600), reportedAt:($n - 60 - 600), clockSkewSec:600, accounts:[]}]}' > "$B/cache/fleet.json"
ages() { "$SG" fleet status | jq -r --argjson n "$(date +%s)" --argjson t "$NOW" '[.macs[] | select(.name == "fast" or .name == "slow")
  | "\(.name):\(.online):\(((.dataAgeSec // -1) - ($n - $t)) | if . >= 55 and . <= 70 then "about 60" else tostring end)"] | join(" ")'; }
assert_eq "$(ages)" "fast:false:about 60 slow:false:about 60" "an offline Mac's data age is on the hub's clock (skew applied)"
assert_eq "$(ages)" "fast:false:about 60 slow:false:about 60" "and stays so on the next offline poll (skew carried)"
rm -rf "$HOME"
finish
