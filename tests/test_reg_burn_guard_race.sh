#!/bin/bash
# Regression C11: burn guard's running total of a session's usage is exact, whatever
# the timing: a line still being written is counted once it is whole (not lost);
# lines written while the hook reads are counted once (not twice); and two hooks of
# one session at the same time never both count the same lines. A hook never waits
# long for another one.
. "$(dirname "$0")/lib.sh"
new_home
B="$HOME/.claude-swap-backup"; mkdir -p "$B/ctx"
msg() { jq -cn --arg id "$1" --argjson o "$2" \
  '{type:"assistant", sessionId:"s", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:5000, cache_creation_input_tokens:0}}}'; }
hook() { jq -cn --arg t "$2" --arg s "$1" '{session_id:$s, transcript_path:$t, tool_name:"Bash"}' | "$SG" burn-guard --hook >/dev/null; }
usd() { awk '{print $2}' "$B/ctx/$1.burn" 2>/dev/null; }
# The exact total: every message read in one go by a fresh session.
R="$HOME/ref.jsonl"; { msg a 1000; msg b 20000; msg c 300000; msg d 4000; } > "$R"
hook ref "$R"; REF="$(usd ref)"
# A perl (what the hook reads the log with) that, once, runs $HOME/inject first (between the hook's size check and its read).
STUB="$HOME/stubbin"; mkdir -p "$STUB"
printf '#!/bin/bash\nif [ -e "$HOME/inject" ]; then mv "$HOME/inject" "$HOME/inject.run"; bash "$HOME/inject.run"; fi\nexec /usr/bin/perl "$@"\n' > "$STUB/perl"
chmod +x "$STUB/perl"

# (a) the hook runs while the last line is half written.
T="$HOME/a.jsonl"; msg a 1000 > "$T"; full="$(msg b 20000)"
printf '%s' "${full:0:40}" >> "$T"; hook sa "$T"
printf '%s\n' "${full:40}" >> "$T"; msg c 300000 >> "$T"; msg d 4000 >> "$T"; hook sa "$T"
assert_eq "$(usd sa)" "$REF" "a half-written line is counted once it is whole"

# (b) two messages are written between the size check and the read.
T="$HOME/b.jsonl"; { msg a 1000; msg b 20000; } > "$T"
printf 'msg() { jq -cn --arg id "$1" --argjson o "$2" %q; }\nmsg c 300000 >> %q; msg d 4000 >> %q\n' \
  '{type:"assistant", sessionId:"s", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:5000, cache_creation_input_tokens:0}}}' "$T" "$T" > "$HOME/inject"
PATH="$STUB:$PATH" hook sb "$T"; hook sb "$T"
assert_eq "$(usd sb)" "$REF" "lines written while the hook reads are counted once"

# (c) a second hook of the same session runs while the first one reads (and two more
# messages arrive in between).
T="$HOME/c.jsonl"; { msg a 1000; msg b 20000; } > "$T"
{ printf 'msg() { jq -cn --arg id "$1" --argjson o "$2" %q; }\nmsg c 300000 >> %q; msg d 4000 >> %q\n' \
  '{type:"assistant", sessionId:"s", message:{id:$id, model:"claude-opus-5-5", usage:{input_tokens:1000, output_tokens:$o, cache_read_input_tokens:5000, cache_creation_input_tokens:0}}}' "$T" "$T"
  printf 'jq -cn --arg t %q %q | %q burn-guard --hook >/dev/null\n' "$T" '{session_id:"sc", transcript_path:$t, tool_name:"Bash"}' "$SG"; } > "$HOME/inject"
s0=$(date +%s); PATH="$STUB:$PATH" hook sc "$T"; s1=$(date +%s)
hook sc "$T"
assert_eq "$(usd sc)" "$REF" "two hooks of one session at once never count a line twice"
assert_le "$((s1 - s0))" 5 "and the second one does not hold the first up for long"
rm -rf "$HOME"
finish
