#!/bin/bash
# swap-guard burn fix: park an unused skill and set the auto-compact window, each
# journaled with what it replaced, and undone exactly.
. "$(dirname "$0")/lib.sh"
new_home
export OVERCLAUDE_MAC_NAME=test-mac
C="$HOME/.claude-swap-backup/cache"; mkdir -p "$C" "$HOME/.claude/skills/old" "$HOME/.claude/skills/checkpoint"
touch "$HOME/.claude/skills/old/SKILL.md"
jq -cn '{days:14, totalUsd:100, macs:[{name:"test-mac", autoCompact:"400000"}],
  unused:[{mac:"test-mac", kind:"skill", name:"old"}, {mac:"test-mac", kind:"skill", name:"checkpoint"}, {mac:"other", kind:"skill", name:"theirs"}],
  waste:[{id:"setup", aux:64000}, {id:"big-context", usd:40}]}' > "$C/burn.14.json"
S="$HOME/.claude/settings.json"
printf '%s\n' '{"model":"opus","modelSettings":{"claude-opus-5-5":{"autoCompactWindow":400000},"claude-fable-5-2":{"autoCompactWindow":500000},"claude-x":{"effort":"high"}}}' > "$S"
cp "$S" "$HOME/settings.orig"

l="$("$SG" burn fix list)"
assert_contains "$l" "skill:old" "an unused skill on this Mac is offered"
assert_absent "$l" "skill:checkpoint" "the kit's own skills are never offered"
assert_absent "$l" "theirs" "another Mac's unused skill is not offered here"
assert_contains "$l" "autocompact:300000" "a large window with much usage over 200k: offered 300k"
assert_contains "$l" "40% of usage" "with the number it should move"

"$SG" burn fix apply skill:old >/dev/null
assert_eq "$([ -d "$HOME/.claude/skills/old" ] && echo here || echo gone)" "gone" "apply: the skill leaves the skills folder"
assert_eq "$([ -f "$HOME/.claude-swap-backup/parked/skills/old/SKILL.md" ] && echo parked)" "parked" "…moved to parked, not deleted"
assert_absent "$("$SG" burn fix list | sed -n '/Applied/q;p')" "skill:old" "an applied fix is no longer offered"
assert_contains "$("$SG" burn fix list)" "setup tokens per session: 64000, now 64000" "applied fixes show the number before and now"
"$SG" burn fix apply skill:checkpoint >/dev/null 2>&1; assert_eq "$?" "1" "a kit skill is refused"
"$SG" burn fix undo skill:old >/dev/null
assert_eq "$([ -f "$HOME/.claude/skills/old/SKILL.md" ] && echo back)" "back" "undo: the skill is back"

"$SG" burn fix apply autocompact:300000 >/dev/null
assert_eq "$(jq -c '[.modelSettings[] | .autoCompactWindow] ' "$S")" "[300000,300000,null]" "apply: every per-model window set, others untouched"
assert_eq "$(jq -r 'has("autoCompactWindow")' "$S")" "false" "no top-level window added when per-model ones exist"
"$SG" burn fix apply autocompact:300000 >/dev/null 2>&1; assert_eq "$?" "1" "applying twice is refused"
"$SG" burn fix undo autocompact:300000 >/dev/null
assert_eq "$(jq -S . "$S")" "$(jq -S . "$HOME/settings.orig")" "undo: the settings are exactly as before"
printf '%s\n' '{"model":"opus"}' > "$S"
"$SG" burn fix apply autocompact:250000 >/dev/null
assert_eq "$(jq -r .autoCompactWindow "$S")" "250000" "no window set before: a top-level one"
"$SG" burn fix undo autocompact:250000 >/dev/null
assert_eq "$(jq -c . "$S")" '{"model":"opus"}' "…and undo removes it again"
"$SG" burn fix apply autocompact:5000 >/dev/null 2>&1; assert_eq "$?" "2" "a tiny window is refused"
finish
