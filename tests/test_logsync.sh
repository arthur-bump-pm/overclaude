#!/bin/bash
# The log reader burn and insights share: a log read in parts (cut mid-line, as a live
# session's log is) gives the same burn and insights answers as one read of the whole
# log; so does a log that shrank, was replaced, changed before the kept place, or was
# left half read, and caches rewritten by another writer. Calls copied into another
# log (a resumed session) count once; the session's name follows /rename.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
BASE="$HOME"
NOW=$(date +%s)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
T0=$((NOW - 7200))
P1=".claude/projects/-w"; P2=".claude/projects/-v"
prompt() { # prompt <session> <epoch> <text>
  jq -cn --arg s "$1" --arg ts "$(iso "$2")" --arg t "$3" --arg cwd "$BASE/myproject" \
    '{type:"user", timestamp:$ts, sessionId:$s, cwd:$cwd, gitBranch:"main", message:{role:"user", content:$t}}'
}
call() { # call <session> <id> <epoch> <output> [tool name] [tool input] [tool id]
  jq -cn --arg s "$1" --arg id "$2" --arg ts "$(iso "$3")" --argjson o "$4" --arg tn "${5:-}" --arg ti "${6:-}" --arg tid "${7:-}" --arg cwd "$BASE/myproject" \
    '{type:"assistant", timestamp:$ts, sessionId:$s, cwd:$cwd, gitBranch:"main",
      message:{id:$id, model:"claude-opus-5-5",
               content:(if $tn == "" then [] else [{type:"tool_use", id:$tid, name:$tn, input:{file_path:$ti, command:$ti}}] end),
               usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:50000, cache_creation_input_tokens:2000}}}'
}
result() { # result <session> <epoch> <tool id> <error 0|1>
  jq -cn --arg s "$1" --arg ts "$(iso "$2")" --arg tid "$3" --argjson e "$4" \
    '{type:"user", timestamp:$ts, sessionId:$s, message:{role:"user", content:[{type:"tool_result", tool_use_id:$tid, is_error:($e == 1), content:"ok"}]}}'
}
log1() {
  prompt s1 "$T0" "add a feature to the parser"
  call s1 m1 $((T0 + 10)) 40 Edit /x/a.py t1
  result s1 $((T0 + 11)) t1 0
  call s1 m1 $((T0 + 12)) 90 Edit /x/a.py t1           # a streaming copy with more output
  jq -cn '{type:"summary", aiTitle:"Parser feature"}'
  prompt s1 $((T0 + 60)) "fix the bug it caused"
  call s1 m2 $((T0 + 70)) 30 Bash "npm test" t2
  result s1 $((T0 + 71)) t2 1
  call s1 m3 $((T0 + 80)) 20 Read /x/a.py t3
  result s1 $((T0 + 81)) t3 0
  jq -cn --arg ts "$(iso $((T0 + 82)))" '{type:"pr-link", sessionId:"s1", timestamp:$ts, prUrl:"https://example.com/pr/1"}'
  prompt s1 $((T0 + 90)) "<command-name>/swap</command-name>"
  call s1 m4 $((T0 + 95)) 10
  jq -cn --arg ts "$(iso $((T0 + 100)))" '{type:"system", subtype:"compact_boundary", sessionId:"s1", timestamp:$ts, compactMetadata:{preTokens:150000, postTokens:20000, trigger:"auto"}}'
  jq -cn '{type:"custom-title", customTitle:"My \"named\" session"}'
  prompt s1 $((T0 + 120)) "now refactor and clean up"
  call s1 m5 $((T0 + 130)) 50 Edit /x/b.py t5
  result s1 $((T0 + 131)) t5 0
  call s1 m6 $((T0 + 140)) 60 Edit /x/b.py t6
}
log2() { # a resumed session: its log starts with copies of m1 and m2
  prompt s2 "$T0" "add a feature to the parser"
  call s2 m1 $((T0 + 10)) 90 Edit /x/a.py t1
  call s2 m2 $((T0 + 70)) 30 Bash "npm test" t2
  prompt s2 $((T0 + 200)) "check the tests again"
  call s2 m7 $((T0 + 210)) 70 Bash "npm test" t7
}
FULL="$BASE/full"; mkdir -p "$FULL"
log1 > "$FULL/1.jsonl"; log2 > "$FULL/2.jsonl"
# raw <home>: this Mac's burn and insights answers, the read times left out
raw() {
  ( export HOME="$1"
    bash -c '. "$1"; _burn_script 7 1' _ "$SG" | bash 2>/dev/null | grep -v '^T0	'
    bash -c '. "$1"; _insights_script 7 1' _ "$SG" | bash 2>/dev/null | grep -v '^T	' ) | LC_ALL=C sort
}
mkhome() { # mkhome <dir>: a home with the logs' folders and the account file
  mkdir -p "$1/$P1" "$1/$P2" "$1/.claude-swap-backup/cache"
  cp "$BASE/.claude-swap-backup/sequence.json" "$1/.claude-swap-backup/"
}
# put <home> <log> <file> <bytes>: the log as its first <bytes> bytes (the same file, grown)
put() {
  local have; have=$(stat -f %z "$1/$3" 2>/dev/null || echo 0)
  tail -c +"$((have + 1))" "$FULL/$2" | head -c "$(($4 - have))" >> "$1/$3"
}
size() { stat -f %z "$FULL/$1"; }

# 1 · one read of the whole logs: the answer every other way must give
R="$BASE/r"; mkhome "$R"; cp "$FULL/1.jsonl" "$R/$P1/s1.jsonl"; cp "$FULL/2.jsonl" "$R/$P2/s2.jsonl"
ref="$(raw "$R")"
assert_contains "$ref" "END" "the one-pass read finishes"
calls="$(printf '%s\n' "$ref" | awk -F '\t' '$1 == "T" && NF == 3 { print $3 }')"
assert_eq "$calls" "7" "seven calls: m1 once (two copies in one log, one in another), m2 once"
assert_contains "$ref" "My \"named\" session" "the session is named as /rename named it"

# 2 · the same logs read in parts, each cut mid-line, then whole
I="$BASE/i"; mkhome "$I"
s1=$(size 1.jsonl); s2=$(size 2.jsonl)
for f in 0.2 0.45 0.7 0.9; do
  put "$I" 1.jsonl "$P1/s1.jsonl" "$(perl -e "print int($s1 * $f) + 7")"
  put "$I" 2.jsonl "$P2/s2.jsonl" "$(perl -e "print int($s2 * $f) + 3")"
  raw "$I" > /dev/null
done
put "$I" 1.jsonl "$P1/s1.jsonl" "$s1"; put "$I" 2.jsonl "$P2/s2.jsonl" "$s2"
assert_eq "$(raw "$I")" "$ref" "read in parts: the same answer as one read"
k1=$(printf '%s' "$I/$P1/s1.jsonl" | /usr/bin/shasum | cut -c1-20)
assert_eq "$(cut -f3 "$I/.claude-swap-backup/cache/logs2/$k1.s" | head -n 1)" "$s1" "the kept place is the end of the last whole line"
# Nothing new: the same answer, nothing read again.
assert_eq "$(raw "$I")" "$ref" "nothing new: the same answer"

# 3 · caches rewritten by another writer (an older kit, spend): the next read puts back its own
rm -f "$I/.claude-swap-backup/cache/burn/$k1.f8" "$I/.claude-swap-backup/cache/spend/$k1.title"
printf 'garbage\n' > "$I/.claude-swap-backup/cache/spend/$k1.tsv"; echo 0 > "$I/.claude-swap-backup/cache/spend/$k1.meta"
assert_eq "$(raw "$I")" "$ref" "caches rewritten elsewhere: the same answer"

# 4 · a log that shrank (rewritten shorter, same file) is read again from the start
head -n 9 "$FULL/1.jsonl" > "$BASE/short"
cat "$BASE/short" > "$I/$P1/s1.jsonl"
R2="$BASE/r2"; mkhome "$R2"; cp "$BASE/short" "$R2/$P1/s1.jsonl"; cp "$FULL/2.jsonl" "$R2/$P2/s2.jsonl"
ref2="$(raw "$R2")"
assert_eq "$(raw "$I")" "$ref2" "a shorter log: read from the start"

# 5 · a log replaced by another file, larger, at the same path
cp "$FULL/1.jsonl" "$BASE/new1"; mv "$BASE/new1" "$I/$P1/s1.jsonl"
assert_eq "$(raw "$I")" "$ref" "a replaced log: read from the start"

# 6 · the bytes just before the kept place changed (in place, same size, then grown): read from the start
perl -e 'open(my $h, "+<", $ARGV[0]) or die; local $/; my $s = <$h>; $s =~ s/"output_tokens":60/"output_tokens":61/ or die; seek($h, 0, 0); print $h $s; close $h' "$I/$P1/s1.jsonl"
call s1 m9 $((T0 + 300)) 5 >> "$I/$P1/s1.jsonl"
R3="$BASE/r3"; mkhome "$R3"; cp "$I/$P1/s1.jsonl" "$R3/$P1/s1.jsonl"; cp "$FULL/2.jsonl" "$R3/$P2/s2.jsonl"
assert_eq "$(raw "$I")" "$(raw "$R3")" "changed before the kept place: read from the start"

# 7 · a read stopped half way (its mark left behind) is done again from the start
call s1 m10 $((T0 + 310)) 5 >> "$I/$P1/s1.jsonl"; cp "$I/$P1/s1.jsonl" "$R3/$P1/s1.jsonl"
: > "$I/.claude-swap-backup/cache/logs2/$k1.dirty"; printf 'junk\n' >> "$I/.claude-swap-backup/cache/logs2/$k1.fc"
assert_eq "$(raw "$I")" "$(raw "$R3")" "a read stopped half way: done again"
[ -e "$I/.claude-swap-backup/cache/logs2/$k1.dirty" ] && fail "the half-way mark is cleared" || pass

# 8 · a subagent's log takes its agent type from the meta file beside it, read in parts too
A="$BASE/a"; mkhome "$A"; mkdir -p "$A/$P1/s1/subagents"
log1 > "$BASE/sub"; printf '{"agentType":"Explore"}\n' > "$A/$P1/s1/subagents/agent-x.meta.json"
head -c 900 "$BASE/sub" > "$A/$P1/s1/subagents/agent-x.jsonl"; raw "$A" > /dev/null
cat "$BASE/sub" > "$A/$P1/s1/subagents/agent-x.jsonl"
got="$(raw "$A" | awk -F '\t' '$1 == "B" && $2 == "agent" { print $3 }')"
assert_eq "$got" "Explore" "a subagent's calls go to its agent type"

# 9 · a nearly full disk: the reader writes nothing and the read still answers; with room it reads as usual
D="$BASE/d"; mkhome "$D"; cp "$FULL/1.jsonl" "$D/$P1/s1.jsonl"; cp "$FULL/2.jsonl" "$D/$P2/s2.jsonl"
out="$(SWAP_LOGS_MIN_FREE_MB=999999999 raw "$D")"
assert_contains "$out" "END" "a nearly full disk: the read still answers"
n=$(find "$D/.claude-swap-backup/cache" -type f \( -name '*.s' -o -name '*.f8' -o -name '*.tsv' \) ! -name index.tsv | wc -l | tr -d ' ')
assert_eq "$n" "0" "a nearly full disk: nothing is written"
assert_eq "$(raw "$D")" "$ref" "with room again: read as usual"

# 10 · many resumed sessions, each log starting with copies of the calls before it (the
# same times, some with more output, under each session's own id): the read over parts
# of the logs at once gives what one pass gives, whatever the number of parts
F="$BASE/f"; mkhome "$F"
for s in 1 2 3 4 5 6 7 8 9; do
  {
    prompt "f$s" "$T0" "add a feature to the parser"
    for c in 1 2 3 4 5 6; do call "f$s" "c$c" $((T0 + c * 10)) $((c * 10 + (s * 7 + c) % 4)); done
    call "f$s" "own$s" $((T0 + 100 + s)) $((s + 1))
    jq -cn --arg t "Fork $s" '{type:"custom-title", customTitle:$t}'
  } > "$F/$P1/f$s.jsonl"
done
one="$(SWAP_LOGS_JOBS=1 raw "$F")"
assert_contains "$one" "Fork 9" "forks: every session is named"
assert_eq "$(printf '%s\n' "$one" | awk -F '\t' '$1 == "T" && NF == 3 { print $3 }')" "15" "forks: each copied call once (6 copied, 9 own)"
for j in 2 3 4 9; do
  assert_eq "$(SWAP_LOGS_JOBS=$j raw "$F")" "$one" "forks read in $j parts: the same answer as one pass"
done
finish
