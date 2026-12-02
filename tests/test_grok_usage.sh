#!/bin/bash
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
HOME="$(mktemp -d)"; export HOME
trap 'rm -rf "$HOME"' EXIT
SG="$REPO/bin/swap-guard"
[ "$("$SG" grok-usage)" = '[]' ]
"$SG" grok-usage record --used-percent 0 --plan Super --reset 2027-01-01T00:00:00Z --source dashboard >/dev/null
"$SG" grok-usage record --used-percent 40 --account second >/dev/null
"$SG" grok-usage record --used-percent 99 --as-of 2020-01-01T00:00:00Z >/dev/null
"$SG" grok-usage | jq -e 'length == 2 and (map(select(.name == "primary"))[0] | .windows[0].pct == 0 and .source == "dashboard" and .plan == "Super")' >/dev/null
[ "$(wc -l < "$HOME/.claude-swap-backup/grok-usage-history.jsonl" | tr -d ' ')" = 3 ]
if "$SG" grok-usage record --used-percent 101 >/dev/null 2>&1; then exit 1; fi
if "$SG" grok-usage record --used-percent NaN >/dev/null 2>&1; then exit 1; fi
if "$SG" grok-usage record --used-percent 2 --reset 2027-01-01 >/dev/null 2>&1; then exit 1; fi
result="$(printf '{"macs":[]}' | bash -c 'source "$1"; _fleet_usage' _ "$SG")"
printf '%s' "$result" | jq -e '.usage | map(select(.alias == "grok"))[0] | .sevenDay.pct == 0 and .room == 100 and .windows[0].id == "weekly" and (.usageAgeSeconds | type == "number")' >/dev/null
SL="$REPO/statusline/statusline-command.sh"
output="$(printf '{}' | SWAP_NO_REFRESH=1 OVERCLAUDE_NO_UPDATE_CHECK=1 bash "$SL" | sed $'s/\033\[[0-9;]*m//g')"
printf '%s' "$output" | grep -q 'grok week 0%'
printf '%s' "$output" | grep -q 'grok:second week 40%'
hidden="$(printf '{}' | SWAP_NO_REFRESH=1 SWAP_HIDE_GROK=1 OVERCLAUDE_NO_UPDATE_CHECK=1 bash "$SL")"
if printf '%s' "$hidden" | grep -q 'grok'; then exit 1; fi
reset="$(date -u -v+7d '+%Y-%m-%dT%H:%M:%SZ')"
"$SG" grok-usage record --used-percent 6 --reset "$reset" --estimated-reset >/dev/null
"$SG" grok-usage record --used-percent 7 | jq -e '.windows[0] | .estimatedReset and .resetsAt != null' >/dev/null
output="$(printf '{}' | SWAP_NO_REFRESH=1 OVERCLAUDE_NO_UPDATE_CHECK=1 bash "$SL" | sed $'s/\033\[[0-9;]*m//g')"
printf '%s' "$output" | grep -Eq 'grok week 7% ↻ ~[A-Z][a-z]{2} .* \([67]d'
printf 'grok usage tests passed\n'
