#!/bin/bash
# Regression B027: a token job (CLAUDE_CODE_OAUTH_TOKEN set: a headless `claude -p` on
# a long-lived token) gets no budget notes from the UserPromptSubmit hook, whatever the
# usage state; the logged-in sessions still do.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
write_seq 2
FUT="$(iso_in 86400)"
cache() { # cache <p5h> <pweek> <pfable>
  cat > "$HOME/.claude-swap-backup/cache/usage.json" <<EOC
{"schemaVersion":2,"accounts":{
 "2":{"lastGood":{"five_hour":{"pct":$1,"resets_at":"$FUT"},"seven_day":{"pct":$2,"resets_at":"$FUT"},
      "scoped":[{"name":"Fable","pct":$3,"resets_at":"$FUT"}]}},
 "1":{"lastGood":{"five_hour":{"pct":5,"resets_at":"$FUT"},"seven_day":{"pct":20,"resets_at":"$FUT"},
      "scoped":[{"name":"Fable","pct":12,"resets_at":"$FUT"}]}}}}
EOC
}
hook() { printf '{"session_id":"%s","prompt":"hi"}' "$1" | "$SG" budget --hook 2>/dev/null; }
n=0
for state in "10 50 82" "10 50 93" "10 50 100" "100 70 20" "10 97 40" "95 99 99"; do
  n=$((n + 1))
  # shellcheck disable=SC2086
  cache $state
  assert_eq "$(CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-test hook "s$n")" "" "B027: no budget note for a token job (5h/week/Fable = $state)"
  assert_eq "$(CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-test hook "s$n")" "" "B027: nor on its next prompt"
  # Control: the same state in a logged-in session (its own band) does get a note.
  [ -n "$(hook "c$n")" ] && pass || fail "control: a logged-in session gets a note at $state"
done
rm -rf "$HOME"
finish
