#!/bin/bash
# Regression lint over the shipped skills (B065, B066, B067, B009, B100):
#   B065 every `swap-guard <cmd>` a skill names exists, and a stub is never given as a
#        command to run (only mentioned as not built);
#   B066 defaults quoted in a skill equal swap-guard's own defaults;
#   B067 the swap skill gives the model no path to switch on its own initiative (the
#        97% Codex fallback belongs to /handoff codex auto);
#   B009 swap and handoff are model-invocable, behind a consent gate;
#   B100 /handoff <target> switches only after the artifact snapshot and the package.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
SK="$REPO/skills"

# swap-guard's subcommands (its dispatch table) and which of them are stubs.
cmds="$(awk '/^main\(\) \{/ { m = 1 } m && /^    [a-z][a-z-]*\)/ { s = $1; sub(/\).*/, "", s); print s } m && /^}/ { exit }' "$SG" | sort -u)"
stubs="$(awk '/^cmd_[a-z_]*\(\) \{ exit 0; \}/ { s = $1; sub(/^cmd_/, "", s); sub(/\(\).*/, "", s); print s }
  /^cmd_[a-z_]*\(\) \{$/ { name = $1; sub(/^cmd_/, "", name); sub(/\(\).*/, "", name); n = 0; stub = 0; next }
  name != "" { n++; if ($0 ~ /not enabled|not implemented|not built/) stub = 1; if ($0 ~ /^}/) { if (stub && n <= 4) print name; name = "" } }' "$SG" | tr '_' '-' | sort -u)"
assert_contains " $(echo $cmds) " " login " "control: the dispatch table was read"
assert_contains " $(echo $stubs) " " schedule-kill " "control: schedule-kill is recognised as a stub"

# B065
bad=""; stubrun=""
for f in "$SK"/*/SKILL.md; do
  while IFS= read -r line; do
    for c in $(printf '%s\n' "$line" | grep -o '`swap-guard [a-z][a-z-]*' | sed 's/^`swap-guard //'); do
      printf '%s\n' "$cmds" | grep -qx "$c" || bad="$bad ${f#"$SK"/}:$c"
      if printf '%s\n' "$stubs" | grep -qx "$c"; then
        # A stub may be named only to say it is not there, never as a step to run.
        case "$line" in *stub*|*"not built"*|*"not enabled"*) :;; *) stubrun="$stubrun ${f#"$SK"/}:$c";; esac
        printf '%s\n' "$line" | grep -qiE "run \`swap-guard $c" && stubrun="$stubrun ${f#"$SK"/}:run-$c"
      fi
    done
  done < "$f"
done
assert_eq "$bad" "" "B065: every swap-guard command a skill names exists"
assert_eq "$stubrun" "" "B065: no skill tells the model to run a stub command"

# B066: the auto-swap threshold swap-guard passes when none is given …
def="$(sed -nE 's/.*cargs\+=\(--threshold ([0-9.]+)\).*/\1/p' "$SG" | head -n 1)"
if [ -z "$def" ]; then
  echo "  note [$T_NAME] this swap-guard sets no default auto threshold: B066 threshold checks skipped"
else
  said="$(grep -iE 'if omitted' "$SK/swap/SKILL.md" | grep -i threshold | grep -oE '[0-9]+(\.[0-9]+)?' | sort -u | tr '\n' ' ')"
  assert_eq "$said" "$def " "B066: the swap skill quotes swap-guard's own default threshold when --threshold is omitted"
  for f in "$SK"/*/SKILL.md; do
    for n in $(grep -oE -- '--threshold [0-9.]+' "$f" | awk '{print $2}' | sort -u); do
      assert_eq "$n" "$def" "B066: --threshold quoted in ${f#"$SK"/} is the default"
    done
  done
fi
# … and the checkpoint lines, where the skill quotes them.
c5="$(sed -nE 's/.*name: "5h", w: [^,]*, line: ([0-9]+).*/\1/p' "$SG" | head -n 1)"
cw="$(sed -nE 's/.*name: "week", w: [^,]*, line: ([0-9]+).*/\1/p' "$SG" | head -n 1)"
cm="$(sed -nE 's/.*w: \., line: ([0-9]+) ?\}.*/\1/p' "$SG" | head -n 1)"
q="$(sed -nE 's/.*5-hour window ([0-9]+)%, week ([0-9]+)%, a per-model limit such as [A-Za-z]+ ([0-9]+)%.*/\1 \2 \3/p' "$SK/swap/SKILL.md" | head -n 1)"
[ -z "$q" ] || [ -z "$c5" ] || assert_eq "$q" "$c5 $cw $cm" "B066: checkpoint lines quoted in the swap skill equal swap-guard's"

# B067: in the swap skill every mention of the Codex fallback hands it to /handoff and
# no sentence lets the model start it or switch on its own.
grants="$(grep -n 'codex auto' "$SK/swap/SKILL.md" | grep -viE 'belongs to the handoff skill|never|invoke the handoff skill')"
assert_eq "$grants" "" "B067: the swap skill leaves the 97% Codex fallback to /handoff codex auto"
assert_eq "$(grep -niE 'may (the parent|you|the model) (invoke|switch|run)' "$SK/swap/SKILL.md")" "" "B067: no sentence in the swap skill permits a switch on the model's own initiative"

# B009
for s in swap handoff; do
  fm="$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$SK/$s/SKILL.md")"
  assert_absent "$fm" "disable-model-invocation: true" "B009: /$s can be started by a plain request (model-invocable)"
  assert_contains "$(grep -i 'consent' "$SK/$s/SKILL.md" | head -n 1)" "onsent" "B009: /$s keeps its consent gate"
done

# B100: in the handoff skill, the first step that runs the switch (`swap-guard switch`
# since 1.15, `cswap switch` before; outside the shared preflight recipe, which only
# defines it) comes after the package is written and after the artifact snapshot.
H="$SK/handoff/SKILL.md"
pkg="$(grep -n '^## Package' "$H" | head -n 1 | cut -d: -f1)"
wr="$(awk -v p="${pkg:-0}" 'NR > p && /^[0-9]+\. Write the package/ { print NR; exit }' "$H")"
art="$(awk -v p="${pkg:-0}" 'NR > p && /swap-guard artifacts/ { print NR; exit }' "$H")"
sw="$(awk '/SHARED:PREFLIGHT-RECIPE BEGIN/ { r = 1 } /SHARED:PREFLIGHT-RECIPE END/ { r = 0; next }
  !r && /^[0-9]+[a-z]?\. / && /(swap-guard|cswap) switch/ && !/codex/ { print NR; exit }' "$H")"
[ -n "$wr" ] && pass || fail "control: the handoff skill has a package-writing step"
[ -n "$sw" ] && [ "$sw" -gt "${wr:-0}" ] && [ "$sw" -gt "${art:-0}" ] && pass ||
  fail "B100: the account switch step comes after the package (and the artifact snapshot)" "switch line=${sw:-none} write=$wr artifacts=${art:-none}"
[ -n "$art" ] && pass || fail "B100: the package step snapshots artifacts (swap-guard artifacts) before the switch"
intro="$(awk '/^## Switching/ { f = 1; next } /SHARED:PREFLIGHT-RECIPE BEGIN/ { exit } f' "$H")"
assert_absent "$intro" "Run this recipe, then continue" "B100: the switching section does not run the whole recipe before packaging"

finish
