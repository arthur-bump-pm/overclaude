#!/bin/bash
# sync.sh, against a throwaway $HOME and a throwaway repo with a local remote:
# live files are pulled in, and --skip-skills leaves the live skills out (a Mac
# whose skills hold rules of its own can still release).
. "$(dirname "$0")/lib.sh"
new_home
R="$HOME/repo"; mkdir -p "$R/bin" "$R/skills/swap" "$HOME/.local/bin" "$HOME/.claude/skills/swap"
cd "$R" || exit 1
git init -q && git config user.email t@example.com && git config user.name t
cp "$REPO/sync.sh" "$REPO/scrub.sh" .
echo "kit v1" > bin/swap-guard; echo "skill v1" > skills/swap/SKILL.md
git add -A; git commit -qm start
git init -q --bare "$HOME/remote.git"; git remote add origin "$HOME/remote.git"
git push -q -u origin HEAD 2>/dev/null
echo "kit v2" > "$HOME/.local/bin/swap-guard"
echo "a rule of this Mac" > "$HOME/.claude/skills/swap/SKILL.md"

out="$(bash sync.sh --dry-run --skip-skills 2>/dev/null)"
assert_contains "$out" "would update: bin/swap-guard" "--skip-skills: the other live files still sync"
assert_absent "$out" "would update: skills/" "--skip-skills: a dry run plans no skill update"
assert_contains "$out" "left out:  skills/swap/SKILL.md" "and says which skill it leaves out"

bash sync.sh --skip-skills "one" >/dev/null 2>&1
assert_eq "$(git show HEAD:bin/swap-guard)" "kit v2" "--skip-skills: the live swap-guard is committed"
assert_eq "$(git show HEAD:skills/swap/SKILL.md)" "skill v1" "--skip-skills: the repo keeps its own skill"
assert_eq "$(cat "$HOME/.claude/skills/swap/SKILL.md")" "a rule of this Mac" "and the live skill is untouched"

bash sync.sh "two" >/dev/null 2>&1
assert_eq "$(git show HEAD:skills/swap/SKILL.md)" "a rule of this Mac" "without it, the live skill is pulled in as before"
assert_eq "$(bash sync.sh --nope >/dev/null 2>&1; echo $?)" "2" "an unknown option is still refused"
cd / && rm -rf "$HOME"
finish
