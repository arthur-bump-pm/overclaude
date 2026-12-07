#!/bin/bash
# An install over an older kit brings the kit's own ~/.zshrc block up to date (before
# 1.15.0 it kept any existing block, so snippet changes never reached installed Macs).
# The user's lines around it stay; a file with broken markers is left alone.
. "$(dirname "$0")/lib.sh"
new_home
R="${OC_REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
B='# --- claude-swap integration (begin) ---'; E='# --- claude-swap integration (end) ---'
printf 'export EDITOR=vim\n%s\nalias swap=%s\n%s\nalias gs="git status"\n' "$B" "'cswap switch'" "$E" > "$HOME/.zshrc"
SWAP_GUARD_NO_LAUNCHCTL=1 bash "$R/install.sh" >/dev/null 2>&1
z="$(cat "$HOME/.zshrc")"
assert_contains "$z" "alias swap='swap-guard switch'" "the old block is replaced by the bundled snippet"
assert_absent "$z" "alias swap='cswap switch'" "the old alias is gone"
assert_contains "$z" 'export EDITOR=vim' "the user's line before the block stays"
assert_contains "$z" 'alias gs="git status"' "the user's line after the block stays"
assert_eq "$(grep -c "^$B$" "$HOME/.zshrc")" "1" "one block, not two"
before="$(cat "$HOME/.zshrc")"
SWAP_GUARD_NO_LAUNCHCTL=1 bash "$R/install.sh" >/dev/null 2>&1
assert_eq "$(cat "$HOME/.zshrc")" "$before" "a second install changes nothing"
# Broken markers (end marker missing): left exactly as it was.
printf 'export EDITOR=vim\n%s\nalias swap=%s\n' "$B" "'cswap switch'" > "$HOME/.zshrc"
before="$(cat "$HOME/.zshrc")"
SWAP_GUARD_NO_LAUNCHCTL=1 bash "$R/install.sh" >/dev/null 2>&1
assert_eq "$(cat "$HOME/.zshrc")" "$before" "a block with a missing end marker is left alone"
# A .zshrc linked into a folder that can't be written (a nix or home-manager store):
# the install still completes and the old block stays (1.15.0 QA: it used to fail it all).
mkdir -p "$HOME/ro"
printf 'export EDITOR=vim\n%s\nalias swap=%s\n%s\n' "$B" "'cswap switch'" "$E" > "$HOME/ro/zshrc"
chmod 444 "$HOME/ro/zshrc"; chmod 555 "$HOME/ro"
rm -f "$HOME/.zshrc"; ln -s "$HOME/ro/zshrc" "$HOME/.zshrc"
out="$(SWAP_GUARD_NO_LAUNCHCTL=1 bash "$R/install.sh" 2>&1)"; rc=$?
assert_eq "$rc" "0" "an unwritable linked .zshrc doesn't fail the install"
assert_contains "$out" "can't write to" "and says the old block was kept"
assert_contains "$(cat "$HOME/ro/zshrc")" "alias swap='cswap switch'" "the unwritable file is untouched"
chmod 755 "$HOME/ro"; chmod 644 "$HOME/ro/zshrc"
rm -rf "$HOME"
finish
