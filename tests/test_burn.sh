#!/bin/bash
# swap-guard burn: where the usage goes (project, git branch, kind of work, model) and
# the waste checks, read from session logs (here only this Mac).
. "$(dirname "$0")/lib.sh"
new_home
write_seq 2
NOW=$(date +%s)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.000Z'; }
P="$HOME/myproject"; mkdir -p "$P/sub"; git -C "$P" init -q -b feat-x 2>/dev/null || { git -C "$P" init -q; git -C "$P" checkout -q -b feat-x; }
L="$HOME/.claude/projects/-w"; mkdir -p "$L"
# call <session> <id> <epoch> <model> <cwd> <branch> <read> <write5m> <tools json>
call() {
  jq -cn --arg s "$1" --arg id "$2" --arg ts "$(iso "$3")" --arg m "$4" --arg cwd "$5" --arg b "$6" \
    --argjson r "$7" --argjson w "$8" --argjson t "$9" \
    '{type:"assistant", timestamp:$ts, sessionId:$s, cwd:$cwd, gitBranch:$b,
      message:{id:$id, model:$m, content:$t,
               usage:{input_tokens:1000, output_tokens:100, cache_read_input_tokens:$r, cache_creation_input_tokens:$w}}}'
}
said() { jq -cn --arg s "$1" --arg t "$2" '{type:"user", sessionId:$s, message:{content:$t}}'; }
result() { # result <session> <tool id> <text> [error] [image]
  jq -cn --arg s "$1" --arg id "$2" --arg t "$3" --argjson e "${4:-false}" --argjson im "${5:-0}" \
    '{type:"user", sessionId:$s, message:{content:[{type:"tool_result", tool_use_id:$id, is_error:$e,
      content:([{type:"text", text:$t}] + (if $im > 0 then [{type:"image", source:{data:"x"}}] else [] end))}]}}'
}
edit() { printf '[{"type":"tool_use","id":"%s","name":"Edit","input":{"file_path":"%s"}}]' "$1" "$2"; }
bash_() { printf '[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":"%s"}}]' "$1" "$2"; }
T0=$((NOW - 2 * 86400))
{ said s1 '<command-name>/checkpoint</command-name>'
  said s1 'fix the login bug please'
  call s1 m1 "$T0"         claude-opus-5-5 "$P/sub" feat-x 300000 0 "$(edit t1 "$P/a.py")"
  result s1 t1 ok
  call s1 m2 $((T0 + 10))  claude-opus-5-5 "$P"     feat-x 300000 0 "$(bash_ t2 'npm test')"
  result s1 t2 failed true
  call s1 m3 $((T0 + 20))  claude-opus-5-5 "$P"     feat-x 300000 0 "$(edit t3 "$P/a.py")"   # redone after the failed run
  result s1 t3 ok
  # 16 minutes later: the cache expired, the whole context is written again
  call s1 m4 $((T0 + 1000)) claude-opus-5-5 "$P"    feat-x 0 100000 '[]'
  call s1 m5 $((T0 + 1010)) claude-opus-5-5 "$P"    feat-x 1000 0 \
    "[{\"type\":\"tool_use\",\"id\":\"r1\",\"name\":\"Read\",\"input\":{\"file_path\":\"$P/b.py\"}},{\"type\":\"tool_use\",\"id\":\"r2\",\"name\":\"Read\",\"input\":{\"file_path\":\"$P/b.py\"}},{\"type\":\"tool_use\",\"id\":\"r3\",\"name\":\"Read\",\"input\":{\"file_path\":\"$P/b.py\"}}]"
  result s1 r1 "$(printf 'x%.0s' $(seq 1 25000))"
  result s1 r2 '' false 1
  jq -cn --arg ts "$(iso $((T0 + 1100)))" '{type:"system", subtype:"compact_boundary", timestamp:$ts, sessionId:"s1", compactMetadata:{preTokens:400000, postTokens:30000, trigger:"auto"}}'
  # the same message streamed twice counts once
  call s1 m5 $((T0 + 1010)) claude-opus-5-5 "$P"    feat-x 1000 0 '[]'
} > "$L/s1.jsonl"
# A subagent of s1, in its own log with the agent type beside it.
mkdir -p "$L/s1/subagents"
call s1 q1 $((T0 + 30)) claude-sonnet-5-5 "$P" feat-x 1000 0 '[]' | jq -c '. + {isSidechain: true}' > "$L/s1/subagents/agent-a1.jsonl"
printf '%s\n' '{"agentType":"Explore"}' > "$L/s1/subagents/agent-a1.meta.json"
{ said s2 '버그 고쳐줘'
  call s2 n1 $((T0 + 50)) claude-opus-5-5 "$HOME" HEAD 1000 0 "$(edit u1 "$HOME/c.py")"
  said s2 '이 기능 추가해줘'
  call s2 n2 $((T0 + 60)) claude-fable-5-1 "$HOME" HEAD 1000 0 "$(edit u2 "$HOME/d.py")"
} > "$L/s2.jsonl"
# The repo moved to another branch just after s1 ran; s3 started in the home folder
# and then worked in the repo, so only the reflog knows its branch.
( cd "$P" && GIT_COMMITTER_DATE="@$((T0 - 3600)) +0000" GIT_AUTHOR_DATE="@$((T0 - 3600)) +0000" git -c user.name=t -c user.email=t@t commit -q --allow-empty -m x \
  && GIT_COMMITTER_DATE="@$((T0 + 1500)) +0000" git -c user.name=t -c user.email=t@t checkout -q -b other ) >/dev/null 2>&1
{ said s3 'run the build'
  call s3 p1 $((T0 + 1600)) claude-opus-5-5 "$HOME" HEAD 1000 0 '[]'
  call s3 p2 $((T0 + 1610)) claude-opus-5-5 "$P" HEAD 1000 0 "$(bash_ v1 'tmux ls')"
  call s3 p3 $((T0 + 1620)) claude-opus-5-5 "$P" HEAD 1000 0 "$(bash_ v2 'cd ~/x && grep -n foo a.py')"
} > "$L/s3.jsonl"
# Week readings on this Mac's active account: 10% → 20% around all of that work.
H0=$(( T0 / 3600 * 3600 ))
{ jq -cn --arg ts "$(iso $((H0 - 600)))" '{ts:$ts, mac:"x", acct:"work", active:true, w:10, resetsAt:"2030-01-01T00:00:00.123Z"}'
  jq -cn --arg ts "$(iso $((H0 + 9000)))" '{ts:$ts, mac:"x", acct:"work", active:true, w:20, resetsAt:"2030-01-01T00:00:00.456Z"}'
} > "$HOME/.claude-swap-backup/usage-history.jsonl"
# A Codex session in the repo: tokens and the Codex week %, no prices.
CX="$HOME/.codex/sessions/2030/01/01"; mkdir -p "$CX"
{ jq -cn --arg ts "$(iso "$T0")" --arg cwd "$P/sub" '{type:"session_meta", timestamp:$ts, payload:{timestamp:$ts, cwd:$cwd}}'
  jq -cn '{type:"turn_context", payload:{model:"gpt-x"}}'
  jq -cn '{type:"event_msg", payload:{type:"token_count", info:{total_token_usage:{input_tokens:1000, cached_input_tokens:500, output_tokens:10}}, rate_limits:{primary:{used_percent:40}}}}'
  jq -cn '{type:"event_msg", payload:{type:"token_count", info:{total_token_usage:{input_tokens:3000000, cached_input_tokens:2000000, output_tokens:20000}}, rate_limits:{primary:{used_percent:42}}}}'
} > "$CX/rollout-2030-01-01T00-00-00-x.jsonl"
# cswap's switch log (local time): on "personal" until a switch to "work" during s1's pause.
lt() { date -r "$1" '+%Y-%m-%d %H:%M:%S'; }
# (in the rotated file: cswap rotates its log, and the switch must still count).
{ printf '%s,123 - INFO - Added account 1: work@example.com\n' "$(lt $((T0 - 9000)))"
  printf '%s,456 - INFO - Switched from account 2 to 1\n' "$(lt $((T0 + 500)))"
} > "$HOME/.claude-swap-backup/claude-swap.log.1"
printf '%s,789 - INFO - Keychain read ok\n' "$(lt $((T0 + 600)))" > "$HOME/.claude-swap-backup/claude-swap.log"
mkdir -p "$HOME/.claude/skills/checkpoint" "$HOME/.claude/skills/neverused"
touch "$HOME/.claude/skills/checkpoint/SKILL.md" "$HOME/.claude/skills/neverused/SKILL.md"
printf '%s\n' '{"modelSettings":{"claude-opus-5-5":{"autoCompactWindow":400000}}}' > "$HOME/.claude/settings.json"

export OVERCLAUDE_MAC_NAME=test-mac
o="$("$SG" burn --days 7)"
j() { printf '%s' "$o" | jq -r "$1"; }
assert_eq "$(j '[.macs[] | .answered] | join(",")')" "true" "this Mac answered"
assert_eq "$(j '.calls')" "11" "eleven calls (a message streamed twice counts once)"
assert_eq "$(j '.byProject[] | select(.name == "~/myproject") | .calls')" "8" "a subfolder of a git repo counts as the repo"
assert_eq "$(j '.byBranch[] | select(.project == "~/myproject" and .branch == "feat-x") | .calls')" "6" "the branch the log recorded"
assert_eq "$(j '.byBranch[] | select(.project == "~") | .branch')" "(not a git repo)" "a folder outside any repo has no branch"
assert_eq "$(j '[.byBranch[] | select(.project == "~/myproject")] | map(.branch + ":" + (.calls | tostring)) | sort | join(",")')" "feat-x:6,other:2" \
  "a session that moved into the repo gets the branch checked out then (from the reflog), not the one it started on"
assert_eq "$(j '.byKind[] | select(.name == "operations") | .calls')" "2" "commands run without editing are operations (and the reply in that turn)"
assert_eq "$(j '.byKind[] | select(.name == "exploration") | .calls')" "1" "a command that only reads, after a cd, is exploration"
assert_eq "$(j '.week.usdPerPct * 1000 | round')" "$(j '.totalUsd / 10 * 1000 | round')" "1% of a week: the usage between two readings over the 10-point rise"
assert_eq "$(j '.byKind[] | select(.name == "debugging") | .calls')" "5" "an English and a Korean bug fix are debugging"
assert_eq "$(j '[.byAccount[] | .name + ":" + (.calls | tostring)] | sort | join(",")')" "personal:6,work:5" "each call billed to the account active then (from the switch log, in local time)"
assert_eq "$(j '[.byProject[] | select(.name == "~/myproject") | .where[] | .mac + "/" + .acct + ":" + (.calls | tostring)] | sort | join(",")')" "test-mac/personal:4,test-mac/work:4" \
  "a project shows which Mac and account its calls ran on"
assert_eq "$(j '[.byBranch[] | select(.branch == "other") | .where[] | .acct] | join(",")')" "work" "so does a branch"
assert_eq "$(j '.sessions[] | select(.session == "s1") | .accounts | join(",")')" "work,personal" "a session that spanned a switch lists both accounts, costliest first (the rewrite after the pause)"
assert_eq "$(j '.sessions[] | select(.session == "s2") | .accounts | join(",")')" "personal" "a session's first call counts toward its own accounts"
assert_eq "$(j '.sessions[] | select(.session == "s3") | .accounts | join(",")')" "work" "and not toward the session before it"
assert_eq "$(j '.byKind[] | select(.name == "testing") | .calls')" "1" "each call by its own tools: running the tests is testing, inside a bug-fix turn"
assert_eq "$(j '.byKind[] | select(.name == "feature") | .calls')" "1" "a Korean 'add this feature' is feature work"
assert_eq "$(j '.byModel[] | select(.name == "fable") | .calls')" "1" "calls per model"
w() { printf '%s' "$o" | jq -r --arg id "$1" --arg n "${2:-}" "[.waste[] | select(.id == \$id and .name == \$n)][0] | $3"; }
assert_eq "$(w big-context '' .count)" "3" "three calls carried over 200k of context"
assert_eq "$(w cache-rewrite '' .count)" "1" "a pause over 5 minutes, then the whole context written again"
assert_eq "$(w cache-rewrite '' '.usd * 100 | round')" "50" "and what that rewrite cost (100k at the 5-minute write price)"
assert_eq "$(w retries '' .count)" "1" "an edit redone after a failed run"
assert_eq "$(w repeat-reads '' '[.count, .aux] | join(",")')" "1,2" "a file read three times: two extra reads"
assert_eq "$(w big-output Read .count)" "1" "a Read output over 20k characters"
assert_eq "$(w images Read .count)" "1" "an image read into context"
assert_eq "$(w tool-errors Bash .count)" "null" "one failure in one run is not flagged"
assert_eq "$(w compactions '' .count)" "1" "compactions counted"
assert_eq "$(j '[.byAgent[] | .name + ":" + (.calls | tostring)] | sort | join(",")')" "Explore:1,main:10" "subagent calls by agent type (from the meta file beside the log)"
assert_eq "$(w compaction-cost '' '.usd * 100 | round')" "83" "compaction estimate, priced by the main session model (not its subagent): 400k read at 0.20 + 30k out at 20 + 30k cached again at 5 (Opus 5.5 per M)"
assert_eq "$(j '[.unused[] | select(.kind == "skill") | .name] | join(",")')" "neverused" "an unused skill is listed; one started with a typed /command is not"
assert_eq "$(j '.macs[0].autoCompact')" "400000" "the auto-compact window from per-model settings"
assert_eq "$(j '.codex | [.sessions, .input, .output, .weekPct] | join(",")')" "1,3000000,20000,42" "Codex: the session's last token totals and week %"
assert_eq "$(j '.codex.byProject[0].name')" "~/myproject" "Codex sessions count under their git repo"
assert_eq "$(j '.unified.byProject[] | select(.source == "Codex" and .name == "~/myproject") | .tokens')" "3020000" "combined project ranking includes Codex input and output"
assert_eq "$(j '[.unified.byProject[] | select(.source == "Claude") | .tokens] | add')" "$(j '[.byProject[].tokens] | add')" "combined ranking uses recorded Claude tokens"
assert_eq "$(j '[.unified.sessions[].source] | unique | sort | join(",")')" "Claude,Codex" "combined session ranking includes both providers"
assert_eq "$(j '.unified.byAccount[] | select(.source == "Codex") | .name')" "primary" "combined accounts retain provider identity"
assert_eq "$(j '[.. | strings | select(startswith(env.HOME))] | length')" "0" "no path carries the home folder (sent as ~)"
t="$("$SG" burn --days 7 --text)"
assert_contains "$t" "By kind of work" "text: the kind-of-work table"
assert_contains "$t" "test-mac · work" "text: where each project ran"
assert_contains "$t" "3M in, 20k out  1 sessions  ~/myproject" "text: the Codex section"
CX2="$HOME/.codex-accounts/work/sessions/2020/01/01"; mkdir -p "$CX2"
{ jq -cn --arg ts "$(iso $((NOW - 9 * 86400)))" --arg cwd "$P" '{type:"session_meta", timestamp:$ts, payload:{id:"old-session", timestamp:$ts, cwd:$cwd}}'
  jq -cn '{type:"turn_context", payload:{model:"gpt-other"}}'
  jq -cn --arg ts "$(iso $((NOW - 8 * 86400)))" '{type:"event_msg", timestamp:$ts, payload:{type:"token_count", info:{total_token_usage:{input_tokens:100, cached_input_tokens:30, output_tokens:10}}}}'
  jq -cn --arg ts "$(iso $((NOW - 86400)))" '{type:"event_msg", timestamp:$ts, payload:{type:"token_count", info:{total_token_usage:{input_tokens:350, cached_input_tokens:80, output_tokens:30}}, rate_limits:{primary:{window_minutes:300,used_percent:99},secondary:{window_minutes:10080,used_percent:33}}}}'
  # Then another model, and a counter that starts over.
  jq -cn '{type:"turn_context", payload:{model:"gpt-second"}}'
  jq -cn --arg ts "$(iso $((NOW - 86300)))" '{type:"event_msg", timestamp:$ts, payload:{type:"token_count", info:{total_token_usage:{input_tokens:200, cached_input_tokens:90, output_tokens:40}}}}'
  jq -cn '{type:"turn_context", payload:{model:"gpt-other"}}'
  # A reading with no limits in it (Codex writes some): the session and its week % stay.
  jq -cn --arg ts "$(iso $((NOW - 86000)))" '{type:"event_msg", timestamp:$ts, payload:{type:"token_count", info:{total_token_usage:{input_tokens:200, cached_input_tokens:90, output_tokens:40}}, rate_limits:{limit_id:"codex",primary:null,secondary:null}}}'
} > "$CX2/rollout-old.jsonl"
mkdir -p "$HOME/.codex-accounts/work/archived_sessions"
cp "$CX2/rollout-old.jsonl" "$HOME/.codex-accounts/work/archived_sessions/rollout-old.jsonl"
mv "$CX2/rollout-old.jsonl" "$HOME/.codex-accounts/work/archived_sessions/rollout-archived-only.jsonl"
cp "$CX/rollout-2030-01-01T00-00-00-x.jsonl" "$HOME/.codex-accounts/work/archived_sessions/rollout-2030-01-01T00-00-00-x.jsonl"
o="$("$SG" burn --days 7 --fresh)"
assert_eq "$(j '.codex.byAccount[] | select(.name == "work") | [.input,.output,.sessions] | join(",")')" "450,60,1" "Codex account counts only token increments inside the range"
assert_eq "$(j '.codex.byModel[] | select(.name == "gpt-other") | .input')" "250" "Codex model breakdown includes other homes"
assert_eq "$(j '.unified.byModel[] | select(.name == "gpt-second") | .tokens')" "240" "a session on two models counts for each, and a counter that starts over is all new"
assert_eq "$(j '[.unified.sessions[] | select(.session == "old-session") | .tokens] | join(",")')" "510" "and is one session with all its tokens"
assert_eq "$(j '.codex.sessions')" "2" "mirrored Codex sessions count once across homes and archived logs"
assert_eq "$(j '.codex.weekPct')" "33" "weekly rate limit is selected by duration, not the primary slot"
assert_contains "$t" "wrote its whole context to cache again" "text: the cache-rewrite finding in words"
# cached: a second read within 10 minutes is served from the cache
call s2 n3 $((T0 + 70)) claude-opus-5-5 "$HOME" HEAD 1000 0 '[]' >> "$L/s2.jsonl"
assert_eq "$("$SG" burn --days 7 | jq -r .calls)" "11" "served from the cache"
assert_eq "$("$SG" burn --days 7 --fresh | jq -r .calls)" "12" "--fresh reads again"
rm -f "$L/s2.jsonl"
assert_eq "$("$SG" burn --days 7 --fresh | jq -r .calls)" "12" "a log deleted since it was read still counts"
"$SG" burn --days x >/dev/null 2>&1; assert_eq "$?" "2" "a bad --days is refused"
finish
