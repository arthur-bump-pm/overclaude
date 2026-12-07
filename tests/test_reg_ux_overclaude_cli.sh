#!/bin/bash
# U7: bare `overclaude` prints what you can do and exits 0 (it was an argparse error);
# U10: `overclaude --help` mentions fleet move and fleet agent.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"
new_home
oc() { (cd "$HOME" && COLUMNS=300 PYTHONPATH="$REPO/src" python3 -c 'import sys; sys.argv = ["overclaude"] + sys.argv[1:]; from overclaude.cli import main; main()' "$@"); }
out="$(oc 2>&1)"; rc=$?
assert_eq "$rc" 0 "U7: bare overclaude exits 0"
assert_contains "$out" "What you can do:" "U7: it says what you can do"
assert_contains "$out" "overclaude doctor" "U7: with the daily commands"
assert_absent "$out" "error:" "U7: not an argparse error"
out="$(oc --help 2>&1 | tr -s " \n" "  ")"   # argparse wraps the help
assert_contains "$out" "move <mac|local> --to <account>" "U10: fleet help mentions move"
assert_contains "$out" "agent on|off|status" "U10: and agent"
rm -rf "$HOME"
finish
