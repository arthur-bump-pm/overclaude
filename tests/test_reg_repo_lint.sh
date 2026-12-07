#!/bin/bash
# Regression B071: no zero-byte files are tracked (a removal once left an empty
# ULTRACODE.md and tests/test_route.sh behind), and every tests/test_*.sh can fail
# (an empty test file passes silently).
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"
command -v git >/dev/null 2>&1 && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || { echo "$T_NAME: SKIPPED (not a git checkout)"; exit 0; }
LIST="$(mktemp "${TMPDIR:-/tmp}/oc-lint.XXXXXX")"
git -C "$REPO" ls-files > "$LIST"
assert_le 11 "$(wc -l < "$LIST" | tr -d ' ')" "control: tracked files listed"
empty=""
while IFS= read -r f; do
  [ -f "$REPO/$f" ] && [ ! -s "$REPO/$f" ] || continue
  case "$f" in
    */__init__.py|*/py.typed) ;;   # Python package markers may be empty
    *) empty="$empty $f" ;;
  esac
done < "$LIST"
rm -f "$LIST"
assert_eq "$empty" "" "B071: no zero-byte tracked files"
# Can fail: lib.sh asserts, an explicit exit 1, set -e, a Python assert or jq -e.
noassert=""
for f in "$REPO"/tests/test_*.sh; do
  grep -qE '(^|[^a-z_])(assert_[a-z]+|pass|fail)( |$)|exit 1|set -e|^ *assert |jq -e' "$f" || noassert="$noassert ${f##*/}"
done
assert_eq "$noassert" "" "B071: every tests/test_*.sh can fail"
finish
