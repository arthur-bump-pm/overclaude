#!/bin/bash
# tests/run.sh — run every tests/test_*.sh; exit 1 if any fails.
# Needs only bash, jq, and macOS userland (stat -f, date -r). No live state is touched.
# Files run OC_TEST_JOBS at a time (default 4; 1 = one after another). Each file has its
# own throwaway $HOME, so they don't share state; output is printed per file, in order.
cd "$(dirname "$0")" || exit 1
jobs="${OC_TEST_JOBS:-4}"
case "$jobs" in ''|*[!0-9]*|0) jobs=4;; esac
out="$(mktemp -d "${TMPDIR:-/tmp}/oc-run.XXXXXX")" || exit 1
trap 'rm -rf "$out"' EXIT
# The slowest files go first so the pool drains evenly (the rest run alphabetically).
slow="test_capture.sh test_remote.sh test_insights.sh test_mem.sh test_codex.sh test_fleet.sh test_usage_history.sh"
{ for t in $slow; do [ -f "$t" ] && echo "$t"; done
  for t in test_*.sh; do case " $slow " in *" $t "*) ;; *) echo "$t";; esac; done; } > "$out/list"
# Each file writes its output to <name>.log and, when it fails, a <name>.fail marker.
# shellcheck disable=SC2016
xargs -P "$jobs" -n 1 /bin/bash -c 'bash "$1" > "$0/$1.log" 2>&1 || : > "$0/$1.fail"' "$out" < "$out/list"
rc=0
for t in test_*.sh; do
  cat "$out/$t.log" 2>/dev/null
  [ -e "$out/$t.fail" ] && rc=1
  [ -e "$out/$t.log" ] || { echo "  FAIL [$t] did not run"; rc=1; }
done
[ "$rc" -eq 0 ] && echo "ALL TESTS PASSED" || echo "TESTS FAILED"
exit "$rc"
