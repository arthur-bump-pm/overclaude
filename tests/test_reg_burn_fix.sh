#!/bin/bash
# Regressions in swap-guard burn fix:
#   B077 apply autocompact refuses (rc 1) and writes nothing while settings.json's env
#        CLAUDE_CODE_AUTO_COMPACT_WINDOW overrides the setting it would change;
#   B078 apply then undo gives back the settings byte for byte, for every fix id and
#        start state; an apply or undo that fails midway leaves the state it found
#        (settings, journal, no temp file).
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
export OVERCLAUDE_MAC_NAME=test-mac
B="$HOME/.claude-swap-backup"; C="$B/cache"; S="$HOME/.claude/settings.json"; J="$B/burn-fixes.jsonl"
mkdir -p "$C"
jq -cn '{days:14, totalUsd:100, macs:[{name:"test-mac", autoCompact:"400000"}],
  unused:[{mac:"test-mac", kind:"skill", name:"old"}], waste:[{id:"setup", aux:64000}, {id:"big-context", usd:40}]}' > "$C/burn.14.json"
journal() { [ -f "$J" ] && wc -l < "$J" | tr -d ' ' || echo 0; }
temps() { find "$HOME/.claude" -maxdepth 1 -name 'settings.json.bf.*' 2>/dev/null | wc -l | tr -d ' '; }
same() { cmp -s "$S" "$HOME/settings.orig" && echo same || echo changed; }

# --- B077: the env setting wins, so apply must refuse and change nothing ---------
for start in \
  '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"500000"}}' \
  '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"500000"},"autoCompactWindow":400000}' \
  '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"450000"},"modelSettings":{"claude-opus-5-5":{"autoCompactWindow":400000}}}'; do
  rm -f "$J"; printf '%s\n' "$start" | jq . > "$S"; cp "$S" "$HOME/settings.orig"; n0=$(journal)
  "$SG" burn fix apply autocompact:300000 >/dev/null 2>&1; rc=$?
  assert_eq "$rc" "1" "B077: apply refuses while env overrides ($start)"
  assert_eq "$(same)" "same" "B077: settings byte-identical ($start)"
  assert_eq "$(journal)" "$n0" "B077: nothing journaled ($start)"
done
rm -f "$J"

# --- B078: apply then undo is the identity -------------------------------------
# Start states as jq writes them (the format Claude Code keeps settings.json in).
i=0
for start in \
  '{"model":"opus","modelSettings":{"claude-opus-5-5":{"autoCompactWindow":400000},"claude-fable-5-2":{"autoCompactWindow":500000},"claude-x":{"effort":"high"}}}' \
  '{"model":"opus","autoCompactWindow":400000,"hooks":{"Stop":[]}}' \
  '{"autoCompactWindow":400000,"modelSettings":{"claude-opus-5-5":{"autoCompactWindow":350000}}}' \
  '{"model":"opus"}' \
  '{}'; do
  for id in autocompact:300000 autocompact:250000; do
    i=$((i + 1)); rm -f "$J"
    printf '%s\n' "$start" | jq . > "$S"; cp "$S" "$HOME/settings.orig"
    "$SG" burn fix apply "$id" >/dev/null 2>&1
    assert_eq "$(same)" "changed" "control: apply $id changed the settings (#$i)"
    "$SG" burn fix undo "$id" >/dev/null 2>&1
    assert_eq "$(same)" "same" "B078: apply+undo $id restores the bytes of $start"
  done
done
mkdir -p "$HOME/.claude/skills/old"; printf 'x\n' > "$HOME/.claude/skills/old/SKILL.md"; rm -f "$J"
"$SG" burn fix apply skill:old >/dev/null 2>&1
assert_eq "$([ -d "$HOME/.claude/skills/old" ] && echo here || echo gone)" "gone" "control: apply skill:old parks it"
"$SG" burn fix undo skill:old >/dev/null 2>&1
assert_eq "$(cat "$HOME/.claude/skills/old/SKILL.md" 2>/dev/null)" "x" "B078: apply+undo skill:old brings it back intact"

# Settings written on one line (hand-edited): undo should still give the same bytes.
printf '%s\n' '{"model":"opus","autoCompactWindow":400000}' > "$S"; cp "$S" "$HOME/settings.orig"; rm -f "$J"
"$SG" burn fix apply autocompact:300000 >/dev/null 2>&1; "$SG" burn fix undo autocompact:300000 >/dev/null 2>&1
assert_eq "$(same)" "same" "B078: apply+undo gives back a one-line settings.json byte for byte"
assert_eq "$(jq -cS . "$S")" "$(jq -cS . "$HOME/settings.orig")" "B078: and the JSON itself is the same"
# An edit made between apply and undo is kept: undo then only puts the setting back.
printf '%s\n' '{"model":"opus","autoCompactWindow":400000}' > "$S"; rm -f "$J"
"$SG" burn fix apply autocompact:300000 >/dev/null 2>&1
jq '.model = "fable"' "$S" > "$S.tmp" && mv "$S.tmp" "$S"
"$SG" burn fix undo autocompact:300000 >/dev/null 2>&1
assert_eq "$(jq -c '[.model, .autoCompactWindow]' "$S")" '["fable",400000]' "B078: an edit made after apply survives undo"

# --- B078: a failing write leaves the state it found ----------------------------
FAILBIN="$HOME/failbin"; mkdir -p "$FAILBIN"
cat > "$FAILBIN/mv" <<'EOF'
#!/bin/bash
for a; do last="$a"; done
case "$last" in */settings.json|*/skills/*|*/parked/skills/*) exit 1;; esac
exec /bin/mv "$@"
EOF
chmod +x "$FAILBIN/mv"
printf '%s\n' '{"model":"opus","autoCompactWindow":400000}' | jq . > "$S"; cp "$S" "$HOME/settings.orig"; rm -f "$J"
PATH="$FAILBIN:$PATH" "$SG" burn fix apply autocompact:300000 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "B078: an apply whose write fails reports failure"
assert_eq "$(same)" "same" "B078: failed apply leaves settings byte-identical"
assert_eq "$(journal)" "0" "B078: failed apply journals nothing (so undo has nothing to replay)"
assert_eq "$(temps)" "0" "B078: failed apply leaves no temp file"
"$SG" burn fix apply autocompact:300000 >/dev/null 2>&1
assert_eq "$(jq -r .autoCompactWindow "$S")" "300000" "control: the same apply works once the write can succeed"
PATH="$FAILBIN:$PATH" "$SG" burn fix undo autocompact:300000 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "B078: an undo whose write fails reports failure"
assert_eq "$(jq -r .autoCompactWindow "$S")" "300000" "B078: failed undo leaves the applied settings"
assert_eq "$(temps)" "0" "B078: failed undo leaves no temp file"
assert_eq "$(jq -r 'select(.action == "undo") | .id' "$J" 2>/dev/null)" "" "B078: failed undo journals nothing"
"$SG" burn fix undo autocompact:300000 >/dev/null 2>&1
assert_eq "$(same)" "same" "B078: a later undo still restores the original bytes"
rm -f "$J"
PATH="$FAILBIN:$PATH" "$SG" burn fix apply skill:old >/dev/null 2>&1
assert_eq "$(cat "$HOME/.claude/skills/old/SKILL.md" 2>/dev/null):$(journal)" "x:0" "B078: a skill park that fails leaves the skill and the journal as they were"

rm -rf "$HOME"
finish
