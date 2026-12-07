#!/bin/bash
# Regression C3: the fleet/insights/remote deadlines stop only processes they started.
# A PID whose process has ended can be reused by any other process: _fleet_kill_tree
# kills a PID (and what runs under it) only while it is still the child of the shell
# that started it, and leaves anything else alone. (Only PIDs this test starts are
# ever stopped, each by its recorded PID.)
. "$(dirname "$0")/lib.sh"
new_home
mine=""
cleanup() { for p in $mine; do kill "$p" 2>/dev/null; done; }
trap cleanup EXIT
# A process that is not ours (its parent has gone, as a reused PID would look).
other="$(bash -c 'sleep 30 >/dev/null 2>&1 & echo $!')"; mine="$mine $other"
r="$(bash -c '. "$1"; { _self_pid 2>/dev/null || _SELF_PID=$$; }; _fleet_kill_tree "$2" "$_SELF_PID"; sleep 0.3; kill -0 "$2" 2>/dev/null && echo alive || echo killed' _ "$SG" "$other")"
assert_eq "$r" "alive" "a PID that is not this shell's child is never killed"
# Our own child, with a child of its own, started inside a command substitution (where
# \$\$ is the top shell, not the one that started it): it and its child are stopped.
r="$(bash -c '. "$1"
  out="$( ( sleep 30 & wait ) & p=$!; sleep 0.3; c="$(pgrep -P "$p")"
          { _self_pid 2>/dev/null || _SELF_PID=$$; }; _fleet_kill_tree "$p" "$_SELF_PID"; sleep 0.3
          kill -0 "$p" 2>/dev/null && echo "parent alive" || echo "parent stopped"
          [ -n "$c" ] && { kill -0 "$c" 2>/dev/null && echo "child alive" || echo "child stopped"; }
          kill "$c" "$p" 2>/dev/null )"
  printf "%s\n" "$out"' _ "$SG" | tr '\n' ',')"
assert_eq "$r" "parent stopped,child stopped," "our own child and its children are stopped"
rm -rf "$HOME"
finish
