#!/bin/bash
# B1: the 97% route note may tell the model to run `swap-guard auto tick` only while
# auto-swap is on. With it off, the note names the account with room and says to
# offer /swap <it>, never to switch on its own.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
write_seq 2
B="$HOME/.claude-swap-backup"; NOW="$(date +%s)"; FUT="$(iso_in 86400)"
cat > "$B/cache/usage.json" <<JSON
{"accounts":{"1":{"fetchedAt":$NOW,"lastGood":{"seven_day":{"pct":40,"resets_at":"$FUT"}}},"2":{"fetchedAt":$NOW,"lastGood":{"seven_day":{"pct":98,"resets_at":"$FUT"}}}}}
JSON
export SWAP_GUARD_NO_LAUNCHCTL=1
hook() { printf '{"session_id":"%s","tool_name":"Bash"}' "$1" | "$SG" checkpoint --hook; }

off="$(hook s-off)"
assert_absent "$off" "auto tick" "auto-swap off: the note never tells the model to switch"
assert_contains "$off" "/swap work" "auto-swap off: it offers /swap with the account that has room"
assert_contains "$off" "do not switch accounts yourself" "auto-swap off: it says the switch is the user's"

mkdir -p "$HOME/Library/LaunchAgents"
printf '<plist/>\n' > "$HOME/Library/LaunchAgents/com.overclaude.autoswap.plist"
on="$(hook s-on)"
assert_contains "$on" "swap-guard auto tick --threshold 97" "auto-swap on: the guarded tick is still requested"
rm -rf "$HOME"
finish
