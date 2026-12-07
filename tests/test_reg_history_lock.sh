#!/bin/bash
# Regressions in the usage-history lock and the swap rows it guards:
#   C1 taking over a stale lock never lets two writers in: a waiter that judged the
#      lock stale, while another process took it over first, leaves the new lock
#      alone; and an old holder's late unlock does not free a lock it lost.
#   C2 a swap row written while the lock is busy (a monthly trim copying the file)
#      is not lost when the trim moves its copy into place.
. "$(dirname "$0")/lib.sh"
new_home
B="$HOME/.claude-swap-backup"; L="$B/cache/usage-history.lock"; H="$B/usage-history.jsonl"
# One kit function in a fresh process, as a separate writer would run it (never for
# more than 20 s: a lock that spins must fail the test, not hang it).
kit() { perl -e 'alarm 20; exec @ARGV' bash -c '. "$1"; shift; "$@"' _ "$SG" "$@"; }
# age_lock: the lock and what is in it, 5 minutes old (a crash leftover).
AGE='t="$(date -v-5M +%Y%m%d%H%M)"; for f in "$L"/* "$L"/.[!.]*; do [ -e "$f" ] && touch -t "$t" "$f"; done; touch -t "$t" "$L"'
age_lock() { L="$L" bash -c "$AGE"; }

# C1a: process A took the lock and died; it is 5 min old. B judges it stale, but just
# then process C takes it over first (an injected pause in B's check). B must then
# NOT take it: C holds it.
kit _uh_lock; age_lock
STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/find" <<S
#!/bin/bash
out="\$(/usr/bin/find "\$@")"
if [ -e "$HOME/race" ] && [ -n "\$out" ]; then
  rm -f "$HOME/race"
  PATH="/usr/bin:/bin:/usr/sbin:/sbin" perl -e 'alarm 20; exec @ARGV' bash -c '. "\$1"; _uh_lock && echo C-got-it' _ "$SG" >> "$HOME/race.log"
fi
printf '%s\n' "\$out"
S
chmod +x "$STUB/find"; : > "$HOME/race"
PATH="$STUB:$PATH" perl -e 'alarm 20; exec @ARGV' bash -c '. "$1"; _uh_lock && echo B-got-it' _ "$SG" >> "$HOME/race.log"
assert_eq "$(tr '\n' ' ' < "$HOME/race.log")" "C-got-it " "C1: only one of two takers of a stale lock gets it"
assert_eq "$([ -d "$L" ] && echo held || echo free)" "held" "C1: and C's lock is still there"
rm -rf "$L" "$HOME/race.log"

# C1b: a holder slower than 2 minutes loses the lock to a taker; its late unlock must
# not free the taker's lock.
L="$L" AGE="$AGE" perl -e 'alarm 40; exec @ARGV' bash -c '. "$1"; _uh_lock || exit 1; bash -c "$AGE"
  perl -e "alarm 20; exec @ARGV" bash -c ". \"\$1\"; _uh_lock" _ "$1" || exit 2
  _uh_unlock; [ -d "$L" ] && echo kept || echo freed' _ "$SG" > "$HOME/slow.out"
assert_eq "$(cat "$HOME/slow.out")" "kept" "C1: a slow holder's late unlock leaves the taker's lock"
rm -rf "$L"

# C2: a trim holds the lock and has copied the file; a swap row comes in (it waits 3 s,
# then writes anyway); the trim moves its copy into place and lets go. The row must
# still reach the file (at the latest with the next locked write).
export OVERCLAUDE_MAC_NAME=testmac
printf '%s\n' '{"ts":"2030-01-01T00:00:00Z","mac":"testmac","acct":"work","w":1}' > "$H"
printf '%s\n' '{"activeAccountNumber":1,"accounts":{"1":{"email":"work@example.com","alias":"work"},"2":{"email":"personal@example.com","alias":"personal"}}}' > "$B/sequence.json"
sw() { printf '{"ts":"2030-01-0%sT00:00:00Z","action":"switched","from":1,"to":2}' "$1"; }
bash -c '. "$1"; _uh_lock || exit 1; cp "$2" "$2.trim"; touch "$3.copied"
  for _ in $(seq 1 100); do [ -e "$3.wrote" ] && break; sleep 0.1; done
  mv "$2.trim" "$2"; _uh_unlock' _ "$SG" "$H" "$HOME/trim" &
trimmer=$!
for _ in $(seq 1 50); do [ -e "$HOME/trim.copied" ] && break; sleep 0.1; done
kit _usage_history_event "$(sw 2)"; : > "$HOME/trim.wrote"
wait "$trimmer"
kit _usage_history_event "$(sw 3)"
assert_eq "$(jq -r 'select(.ev == "swap") | .ts[0:10]' "$H" | sort | tr '\n' ' ')" "2030-01-02 2030-01-03 " "C2: a swap row written during a trim is not lost"
assert_eq "$(find "$B/cache" -name 'usage-history.spool*' | wc -l | tr -d ' ')" "0" "C2: and nothing is left waiting"
rm -rf "$HOME"
finish
