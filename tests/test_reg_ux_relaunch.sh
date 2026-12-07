#!/bin/bash
# The claude() wrapper in shell/zshrc-snippet.sh (needs zsh; skipped without it):
#   B6  a handoff/restart relaunch keeps the whitelisted flags of the first launch
#       (--model, --permission-mode, --effort, --add-dir, --autocompact in both
#       "--flag X" and "--flag=X" forms, --dangerously-skip-permissions) and drops the rest;
#   B5  the relaunch window is the package's 10 minutes (it was 5), and a timed-out
#       relaunch says what to do in plain words (no "claude-swap" in it);
#   R3  a relaunch that carries flags says so first, in one line; one without flags says nothing;
#   R3  the panic alias `swap` is the one switching command (swap-guard switch).
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
ZSH="$(command -v zsh 2>/dev/null)"
if [ -z "$ZSH" ]; then echo "  note [$T_NAME] zsh not found: skipped"; finish; exit $?; fi
new_home
STUB="$HOME/stubbin"; mkdir -p "$STUB" "$HOME/proj"
ln -s "$SG" "$STUB/swap-guard"
# claude: logs its arguments; while $HOME/arm holds a flag JSON, the first call writes it
# as this folder's relaunch flag (what /handoff or /swap … restart leaves behind).
cat > "$STUB/claude" <<'EOS'
#!/bin/bash
printf '%s\n' "$*" >> "$HOME/calls"
if [ -s "$HOME/arm" ]; then
  f="$(swap-guard path flag --cwd "$PWD")"
  jq -c --arg cwd "$PWD" --argjson created "$(( $(date +%s) - ${AGE:-0} ))" '. + {cwd:$cwd, created:$created}' "$HOME/arm" > "$f"
  rm -f "$HOME/arm"
fi
exit 0
EOS
chmod +x "$STUB/claude"
export PATH="$STUB:$PATH"
run() { # run <flag-json> <age-sec> <claude args...>
  local j="$1" age="$2"; shift 2
  rm -f "$HOME/calls"; printf '%s\n' "$j" > "$HOME/arm"
  AGE="$age" "$ZSH" -f -c 'source "$1"; shift; cd "$HOME/proj" && claude "$@"' zsh "$REPO/shell/zshrc-snippet.sh" "$@" 2> "$HOME/err"
}
second() { sed -n 2p "$HOME/calls"; }

run '{"mode":"handoff"}' 0 --model opus --autocompact=400000 -p "fix the bug" --dangerously-skip-permissions --resume abc --effort high --verbose --add-dir /tmp/x
assert_eq "$(second)" "--model opus --autocompact=400000 --dangerously-skip-permissions --effort high --add-dir /tmp/x" "B6: handoff relaunch keeps the whitelisted flags only"
assert_eq "$(cat "$HOME/err")" "overclaude: relaunching with --model opus --autocompact=400000 --dangerously-skip-permissions --effort high --add-dir /tmp/x (as before)" "R3: the relaunch names the flags it carries, in one line"
run '{"mode":"restart","sessionId":"s-123"}' 0 --permission-mode=plan --model=sonnet "a prompt" --autocompact 300000 -c
assert_eq "$(second)" "--permission-mode=plan --model=sonnet --autocompact 300000 --resume s-123" "B6: restart relaunch keeps them before --resume"
assert_contains "$(cat "$HOME/err")" "relaunching with --permission-mode=plan --model=sonnet --autocompact 300000 (as before)" "R3: a restart says so too"
run '{"mode":"handoff"}' 0 --model
assert_eq "$(cat "$HOME/err")" "" "R3: no flags carried, no line"
assert_eq "$(second)" "" "B6: a trailing value flag without its value is dropped"
assert_eq "$(sed -n 1p "$HOME/calls")" "--model" "control: the first launch gets every argument as typed"

run '{"mode":"handoff"}' 420
assert_eq "$(wc -l < "$HOME/calls" | tr -d ' ')" "2" "B5: a 7-minute-old handoff still relaunches (the package lasts 10 minutes)"
run '{"mode":"handoff"}' 700
assert_eq "$(wc -l < "$HOME/calls" | tr -d ' ')" "1" "control: past 10 minutes there is no relaunch"
assert_contains "$(cat "$HOME/err")" "/handoff restore" "B5: a timed-out relaunch says how to load the handoff"
assert_absent "$(cat "$HOME/err")" "claude-swap" "B5: no internal name in the message"
assert_eq "$("$ZSH" -f -c 'source "$1"; alias swap' zsh "$REPO/shell/zshrc-snippet.sh")" "swap='swap-guard switch'" "R3: the panic alias runs swap-guard switch"
rm -rf "$HOME"
finish
