#!/bin/bash
# Regression B087 + B088 (property): cswap rotates its switch log (claude-swap.log →
# .1 → .2 …). However the same switch history is split across the rotations, spend,
# burn, insights and the artifact backfill must credit the same accounts as with one
# unrotated log. (Before 1.14.0 spend, insights and the backfill read only the newest
# file, so work before its first line went to the wrong account.) cswap never gzips
# its rotations and the readers only take .1–.9, so no .gz case.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
write_seq 2
export OVERCLAUDE_MAC_NAME=test-mac
ST="$HOME/.claude-swap-backup"; NOW=$(date +%s); D=86400
mkdir -p "$ST/configs"
echo '{"oauthAccount":{"organizationRateLimitTier":"default_claude_max_20x"}}' > "$ST/configs/.claude-config-1-work@example.com.json"
echo '{"oauthAccount":{"organizationRateLimitTier":"default_claude_max_5x"}}'  > "$ST/configs/.claude-config-2-personal@example.com.json"
loc() { date -r "$1" '+%Y-%m-%d %H:%M:%S'; }
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }

# The whole switch history (local time), with lines that are not switches between.
FULL="$HOME/full.log"
{ echo "$(loc $((NOW - 6 * D))),100 - INFO - Switched from account 2 to 1"
  echo "$(loc $((NOW - 6 * D + 60))),101 - INFO - Keychain read ok"
  echo "$(loc $((NOW - 5 * D))),102 - INFO - Switched from account 1 to 2"
  echo "$(loc $((NOW - 4 * D))),103 - INFO - Switched from account 2 to 1"
  echo "$(loc $((NOW - 4 * D + 60))),104 - WARNING - usage read failed"
  echo "$(loc $((NOW - 3 * D))),105 - INFO - Switched from account 1 to 2"
  echo "$(loc $((NOW - 2 * D))),106 - INFO - Switched from account 2 to 1"
  echo "$(loc $((NOW - 2 * D + 60))),107 - INFO - Keychain read ok"
} > "$FULL"

# Work in each interval, sized so every account total is a unique sum:
# before the first switch → personal (2), then 1, 2, 1, 2, 1.
T="$HOME/.claude/projects/-w"; mkdir -p "$T"
msg() { # msg <id> <epoch> <input tokens>
  jq -cn --arg id "$1" --arg ts "$(iso "$2")" --argjson i "$3" --arg cwd "$HOME/myproject" \
    '{type:"assistant", timestamp:$ts, sessionId:"r1", cwd:$cwd, message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:$i, output_tokens:0}}}'
}
art() { # art <n> <epoch>: one published artifact
  jq -cn --arg n "$1" '{type:"assistant", sessionId:"r2", message:{content:[{type:"tool_use", id:("t" + $n), name:"Artifact", input:{file_path:"/nonexistent/x.html"}}]}}'
  jq -cn --arg n "$1" --arg ts "$(iso "$2")" '{type:"user", timestamp:$ts, sessionId:"r2", message:{content:[{type:"tool_result", tool_use_id:("t" + $n)}]},
    toolUseResult:{url:("https://claude.ai/code/artifact/art-" + $n), artifact_id:("art-" + $n), title:("A" + $n), path:"/nonexistent/x.html"}}'
}
k=0
for off in 156 132 108 84 60 24; do   # hours ago: one point inside each interval
  k=$((k + 1))
  msg "m$k" $((NOW - off * 3600)) $(( (1 << (k - 1)) * 100000 ))
done > "$T/r1.jsonl"
k=0
for off in 156 132 108 84 60 24; do k=$((k + 1)); art "$k" $((NOW - off * 3600)); done > "$T/r2.jsonl"

# split <spec>: write the full history as rotations. spec = "file:count ..." oldest
# first; file 0 is the live log; the last count may be "rest".
split_log() {
  rm -f "$ST"/claude-swap.log "$ST"/claude-swap.log.*
  : > "$ST/claude-swap.log"
  local from=1 part f n to
  for part in $1; do
    f="${part%%:*}"; n="${part#*:}"
    if [ "$n" = rest ]; then to=1000000; else to=$((from + n - 1)); fi
    if [ "$f" = 0 ]; then dst="$ST/claude-swap.log"; else dst="$ST/claude-swap.log.$f"; fi
    [ "$n" = 0 ] || sed -n "${from},${to}p" "$FULL" > "$dst"
    from=$((to + 1))
  done
}

# owners: one line per reader, the account each one credited.
owners() {
  rm -rf "$ST/cache" "$ST/artifacts"; mkdir -p "$ST/cache"
  printf 'spend %s\n' "$("$SG" spend --days 7 2>/dev/null | jq -c '[.byAccount[] | "\(.slot)=\(.usd * 100 | round)"] | sort')"
  printf 'burn %s\n' "$("$SG" burn --days 7 --fresh 2>/dev/null | jq -c '[.byAccount[] | "\(.name)=\(.calls)"] | sort')"
  printf 'insights %s\n' "$("$SG" insights --days 7 --fresh 2>/dev/null | jq -c '[.accounts[] | "\(.alias)=\(.usd * 100 | round)"] | sort')"
  "$SG" artifacts index >/dev/null 2>&1
  printf 'artifacts %s\n' "$(jq -sc '[.[] | select(.kind == "publish") | "\(.artifact_id)=\(.slot)"] | sort' "$ST/artifacts/index.jsonl" 2>/dev/null)"
}

split_log "0:rest"
base="$(owners)"
# The unrotated answer is itself right (control: holds on every version).
assert_eq "$(printf '%s\n' "$base" | sed -n 's/^artifacts //p')" \
  '["art-1=null","art-2=1","art-3=2","art-4=1","art-5=2","art-6=1"]' "unrotated: each artifact owned by the account active when it was published (none known before the first switch)"
assert_contains "$(printf '%s\n' "$base" | sed -n 's/^burn //p')" '"personal=3"' "unrotated: burn bills 3 calls to personal"
assert_contains "$(printf '%s\n' "$base" | sed -n 's/^burn //p')" '"work=3"' "unrotated: and 3 to work"
sp="$(printf '%s\n' "$base" | sed -n 's/^spend //p')"
[ "$sp" != "[]" ] && [ -n "$sp" ] && pass || fail "unrotated: spend credits accounts" "$sp"
ins="$(printf '%s\n' "$base" | sed -n 's/^insights //p')"
[ "$ins" != "[]" ] && [ -n "$ins" ] && pass || fail "unrotated: insights credits accounts" "$ins"

# The property: every split gives exactly the unrotated answer, reader by reader.
for spec in "1:rest" "1:1 0:rest" "3:2 2:2 1:2 0:rest" "9:4 1:rest" "2:4 1:rest 0:0"; do
  split_log "$spec"
  got="$(owners)"
  for r in spend burn insights artifacts; do
    assert_eq "$(printf '%s\n' "$got" | sed -n "s/^$r //p")" "$(printf '%s\n' "$base" | sed -n "s/^$r //p")" "$r: rotations [$spec] credit the same accounts as one log"
  done
done

rm -rf "$HOME"
finish
