#!/bin/bash
# Copies in the logs: a forked session's log starts with the whole session before it
# (each line marked "forkedFrom"), a resumed one can start with unmarked copies. burn
# counts each call, tool use and compaction once, on the session that made it, only
# from the days asked for, and still counts a log deleted since it was read.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
export OVERCLAUDE_MAC_NAME=test-mac
NOW=$(date +%s)
T0=$((NOW - 7200))
L="$HOME/.claude/projects/-w"; mkdir -p "$L"
C="$HOME/.claude-swap-backup/cache"
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
prompt() { # prompt <session> <epoch> <text>
  jq -cn --arg s "$1" --arg ts "$(iso "$2")" --arg t "$3" --arg cwd "$HOME/myproject" \
    '{type:"user", timestamp:$ts, sessionId:$s, cwd:$cwd, gitBranch:"main", message:{role:"user", content:$t}}'
}
call() { # call <session> <id> <epoch> <context> [tool name] [tool input] [tool id]
  jq -cn --arg s "$1" --arg id "$2" --arg ts "$(iso "$3")" --argjson c "$4" --arg tn "${5:-}" --arg ti "${6:-}" --arg tid "${7:-}" --arg cwd "$HOME/myproject" \
    '{type:"assistant", timestamp:$ts, sessionId:$s, cwd:$cwd, gitBranch:"main",
      message:{id:$id, model:"claude-opus-5-5",
               content:(if $tn == "" then [] else [{type:"tool_use", id:$tid, name:$tn, input:{file_path:$ti, command:$ti, skill:$ti}}] end),
               usage:{input_tokens:1000, output_tokens:50, cache_read_input_tokens:($c - 1000), cache_creation_input_tokens:0}}}'
}
result() { # result <session> <epoch> <tool id> <error 0|1> <characters> <images>
  jq -cn --arg s "$1" --arg ts "$(iso "$2")" --arg tid "$3" --argjson e "$4" --argjson n "$5" --argjson im "$6" \
    '{type:"user", timestamp:$ts, sessionId:$s, message:{role:"user", content:[{type:"tool_result", tool_use_id:$tid, is_error:($e == 1),
      content:([{type:"text", text:("x" * $n)}] + [range($im) | {type:"image", source:{data:"x"}}])}]}}'
}
compact() { # compact <session> <epoch>
  jq -cn --arg s "$1" --arg ts "$(iso "$2")" '{type:"system", subtype:"compact_boundary", sessionId:$s, timestamp:$ts, compactMetadata:{preTokens:300000, postTokens:20000, trigger:"auto"}}'
}
# The session the forks come from: three failed Bash runs of ten, a file read three
# times (once over 20,000 characters, once with an image), a skill, one compaction.
origin() { # origin <session>
  prompt "$1" "$T0" "fix the login bug"
  call "$1" a1 $((T0 + 1)) 60000 Read /x/a.py r1; result "$1" $((T0 + 2)) r1 0 25000 0
  call "$1" a2 $((T0 + 3)) 61000 Read /x/a.py r2; result "$1" $((T0 + 4)) r2 0 10 1
  call "$1" a3 $((T0 + 5)) 62000 Read /x/a.py r3; result "$1" $((T0 + 6)) r3 0 10 0
  local i
  for i in 0 1 2 3 4 5 6 7 8 9; do
    call "$1" "b$i" $((T0 + 10 + i * 2)) 63000 Bash "npm test" "t$i"; result "$1" $((T0 + 11 + i * 2)) "t$i" $((i < 3)) 10 0
  done
  call "$1" a4 $((T0 + 40)) 64000 Skill checkpoint k1; result "$1" $((T0 + 41)) k1 0 10 0
  compact "$1" $((T0 + 50))
}
own() { # own <session> <n>: what a fork does after its copied part
  prompt "$1" $((T0 + 100 * $2)) "write the notes"
  call "$1" "own$2" $((T0 + 100 * $2 + 1)) 30000 Edit "/x/n$2.md" "e$2"; result "$1" $((T0 + 100 * $2 + 2)) "e$2" 0 10 0
  call "$1" "own$2b" $((T0 + 100 * $2 + 3)) 31000; call "$1" "own$2c" $((T0 + 100 * $2 + 4)) 32000
}
mark() { jq -c --arg o "$1" '. + {forkedFrom: {messageUuid: "u", sessionId: $o}}'; }
b() { "$SG" burn --days 7 --fresh; }
w() { printf '%s' "$o" | jq -r --arg id "$1" --arg n "${2:-}" "[.waste[] | select(.id == \$id and .name == \$n)][0] | $3"; }
j() { printf '%s' "$o" | jq -r "$1"; }
facts() { # facts: the numbers copies used to inflate
  printf '%s %s %s %s %s %s' "$(w compactions '' .count)" "$(w big-output Read '[.count, .aux] | join("/")')" "$(w images Read .count)" \
    "$(w tool-errors Bash '[.count, .aux] | join("/")')" "$(w repeat-reads '' '[.count, .aux] | join("/")')" "$(j '[.used[]? | select(.name == "checkpoint") | .n] | add')"
}

# 1 · the session alone
origin s0 > "$L/s0.jsonl"
o="$(b)"; alone="$(facts)"
assert_eq "$(j .calls)" "14" "the session alone: 14 calls"
assert_eq "$alone" "1 1/25000 1 3/10 1/2 $(j '[.used[]? | select(.name == "checkpoint") | .n] | add')" "and its tool uses, each once"

# 2 · three forks, each log led by a marked copy of all of it
for n in 1 2 3; do { origin "f$n" | mark s0; own "f$n" "$n"; } > "$L/f$n.jsonl"; done
o="$(b)"
assert_eq "$(j .calls)" "23" "three forks add only their own 9 calls"
assert_eq "$(facts)" "$alone" "and none of the copied tool uses, reads, images, failures or compactions"
assert_eq "$(j '[.sessions[] | .session + ":" + (.compactions | tostring) + ":" + (.edits | tostring)] | sort | join(",")')" "f1:0:1,f2:0:1,f3:0:1,s0:1:0" \
  "each session has its own compactions and edits only"
k="$(printf '%s' "$L/f1.jsonl" | /usr/bin/shasum | cut -c1-20)"
assert_eq "$(/usr/bin/grep -c '^C' "$C/burn/$k.f8")" "3" "a copied line is passed over, not kept"
assert_eq "$(wc -l < "$C/spend/$k.tsv" | tr -d ' ')" "3" "nor priced for insights"
assert_eq "$(w setup '' '[.count, .aux] | join("/")')" "1/60000" "what a session starts with: the first call of a session that is no fork"
ins="$("$SG" insights --days 7 --fresh)"
assert_eq "$(printf '%s' "$ins" | jq -c '[.. | objects | select(has("session") and has("usd")) | .session] | unique')" '["f1","f2","f3","s0"]' "insights: the same sessions"

# 3 · a fork read in parts, cut inside the copied part and after it: the same answer
{ origin f4 | mark s0; own f4 4; } > "$HOME/f4"; cat "$HOME/f4" > "$L/f4.jsonl"
o="$(b)"; ref="$(printf '%s' "$o" | jq -S 'walk(if type == "object" then del(.generatedAt, .readAt, .ts) else . end)')"
rm -rf "$C/burn" "$C/spend" "$C/logs2"
n="$(stat -f %z "$HOME/f4")"
for p in 30 70 95 98 99; do head -c $((n * p / 100)) "$HOME/f4" > "$HOME/part"; cat "$HOME/part" > "$L/f4.jsonl"; b > /dev/null; done
cat "$HOME/f4" > "$L/f4.jsonl"
got="$(b | jq -S 'walk(if type == "object" then del(.generatedAt, .readAt, .ts) else . end)')"
[ "$got" = "$ref" ] && pass || fail "a fork read in parts: the same answer ($(diff <(printf '%s' "$ref") <(printf '%s' "$got") | head -n 6))"

# 4 · the session the forks came from is deleted after it was read: it still counts, once
rm -f "$L/s0.jsonl"
o="$(b)"
assert_eq "$(j .calls)" "26" "a log deleted since: its calls still count"
assert_eq "$(facts)" "$alone" "and its tool uses"
ins="$("$SG" insights --days 7 --fresh)"
assert_contains "$(printf '%s' "$ins" | jq -c '[.. | objects | select(has("session") and has("usd")) | .session] | unique')" '"s0"' "in insights too"

# 5 · nothing kept of that session (it was gone before the first read): the copies stand in, once
rm -rf "$C/burn" "$C/spend" "$C/logs2"
o="$(b)"
assert_eq "$(j .calls)" "26" "an unknown source session: its calls are read from a copy, once"
assert_eq "$(facts)" "$alone" "and its tool uses, once over four copies"

# 6 · copies without the mark (a resumed session)
rm -rf "$C/burn" "$C/spend" "$C/logs2" "$L"; mkdir -p "$L"
origin s0 > "$L/s0.jsonl"
for n in 1 2; do { origin "r$n"; own "r$n" "$n"; } > "$L/r$n.jsonl"; done
o="$(b)"
assert_eq "$(j .calls)" "20" "unmarked copies: each call once"
assert_eq "$(facts)" "$alone" "each tool use and compaction once"

# 7 · only the days asked for: an old session's tool uses in a log still written to
rm -rf "$C/burn" "$C/spend" "$C/logs2" "$L"; mkdir -p "$L"
T1=$T0; T0=$((NOW - 20 * 86400)); origin s0 > "$L/s0.jsonl"; T0=$T1
own s0 1 >> "$L/s0.jsonl"
o="$(b)"
assert_eq "$(j .calls) $(w compactions '' .count) $(w big-output Read .count) $(w images Read .count) $(w repeat-reads '' .count)" "3 0 null null 0" "tool uses from before the range are left out, as their calls are"

# 8 · a result that comes after the next prompt belongs to its tool use
rm -rf "$C/burn" "$C/spend" "$C/logs2" "$L"; mkdir -p "$L"
{ prompt s0 "$T0" "look at it"; call s0 a1 $((T0 + 1)) 60000 Read /x/a.py r1; prompt s0 $((T0 + 5)) "and this"; result s0 $((T0 + 6)) r1 0 25000 0
  call s0 a2 $((T0 + 7)) 60000; } > "$L/s0.jsonl"
o="$(b)"
assert_eq "$(w big-output Read '[.count, .aux] | join("/")')" "1/25000" "a late result is counted"
# and a message still being written when the next prompt came keeps its time in the next part
prompt s0 $((T0 + 8)) "one more" >> "$L/s0.jsonl"; b > /dev/null
{ call s0 a2 $((T0 + 7)) 60000 Read /x/b.py r2; result s0 $((T0 + 9)) r2 0 10 1; } >> "$L/s0.jsonl"
o="$(b)"
assert_eq "$(w images Read .count)" "1" "a tool use written after the next prompt, read in parts, is counted"

# 9 · a subagent's start is told apart from a session's
mkdir -p "$L/s0/subagents"
{ call s0 q1 $((T0 + 10)) 12000; call s0 q2 $((T0 + 11)) 13000; call s0 q3 $((T0 + 12)) 14000; } | jq -c '. + {isSidechain: true}' > "$L/s0/subagents/agent-a.jsonl"
printf '%s\n' '{"agentType":"Explore"}' > "$L/s0/subagents/agent-a.meta.json"
call s0 a3 $((T0 + 20)) 60000 >> "$L/s0.jsonl"
o="$(b)"
assert_eq "$(w setup '' .aux) $(w setup-agents '' .aux)" "60000 12000" "a session starts at 60k, a subagent at 12k"
assert_contains "$("$SG" burn --days 7 --text)" "a subagent starts at about 12k" "text: the subagent's start"

# 10 · a log deleted before this version read it: the older kit's facts give its calls and compactions
rm -f "$L/s0/subagents/agent-a.jsonl"
gone="$L/gone.jsonl"; k="$(printf '%s' "$gone" | /usr/bin/shasum | cut -c1-20)"
printf '%s\t%s\n' "$gone" "$k" >> "$C/burn/index.tsv"; printf '%s 100\n' "$((NOW - 3600))" > "$C/burn/$k.m"
{ for n in 1 2; do printf 'C\tz%s\t%s\tclaude-opus-5-5\t1000\t0\t0\t9000\t50\tsz\tmain\t~/myproject\tmain\tcoding\t0\t0\n' "$n" "$((NOW - 3600 + n))"; done
  printf 'K\t%s\tsz\t300000\t20000\tauto\n' "$((NOW - 3000))"
  printf 'K\t%s\tsz2\t300000\t20000\tauto\n' "$((NOW - 3000))"
  printf 'O\tsz\tBash\t99999\nE\tBash\t50\t50\nR\tsz\t/x/z\t9\n'; } > "$C/burn/$k.f7"
before="$(j .calls)"; o="$(b)"
assert_eq "$(( $(j .calls) - before )) $(w compactions '' .count) $(w big-output Bash .count) $(w tool-errors Bash .count)" "2 1 null null" \
  "an older kit's facts: calls and compactions count once, its sums (which held copies) do not"
printf '%s 100\n' "$((NOW - 30 * 86400))" > "$C/burn/$k.m"
o="$(b)"; assert_eq "$(( $(j .calls) - before ))" "0" "not when the log was last written before the range"

# 11 · what an older kit kept goes once it is not used any more
mkdir -p "$C/logs"; : > "$C/logs/abc.s"; : > "$C/burn/abc.f7"; : > "$C/burn/abc.f8"; : > "$C/burn/abd.f7"
rm -f "$C/burn/.swept"; b > /dev/null
[ -e "$C/logs/abc.s" ] && [ -e "$C/burn/abc.f7" ] && pass || fail "an older kit still reads here: its files stay"
touch -t 202001010000 "$C/logs/abc.s"; rm -f "$C/burn/.swept"; b > /dev/null
[ ! -e "$C/logs" ] && [ ! -e "$C/burn/abc.f7" ] && [ -e "$C/burn/abd.f7" ] && pass || fail "not used for 3 days: its files go, but not facts only it has"
finish
