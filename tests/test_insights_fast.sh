#!/bin/bash
# The fleet reads stay fast (the release gate runs this): insights' rows pass
# (_insights_rows) leaves out the Codex quota readings Huddle would not draw and reads
# the history rows' dates once, and must give exactly what the plain jq gives; a read
# waiting on a slow Mac can show the others first (--stream), for burn too.
. "$(dirname "$0")/lib.sh"
new_home
write_seq 1
ST="$HOME/.claude-swap-backup"
NOW=$(date +%s)
D=86400
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%SZ'; }
q() { # q <account> <identity|null> <minutes> <t> <pct> — a quota row as the collector writes it
  local id='null'; [ "$2" = null ] || id="\"$2\""
  printf 'Q\t{"account": "%s", "identity": %s, "minutes": %s, "t": %s, "pct": %s}\n' "$1" "$id" "$3" "$4" "$5"
}

# Two Macs' answers. worker1: a long flat week (3,000 readings at 40%, then 41%), a
# repeated time, readings from before the window, a 5-hour window, and a profile with
# no identity whose only identity comes from its activity. worker2: the same login
# under another name, its readings between worker1's, one of them different (it must
# keep worker1's readings around it), and the same time as one of worker1's.
w1="$HOME/w1.raw"; w2="$HOME/w2.raw"
{
  printf 'M\tw1\nT\t%s\n' "$((NOW - 60))"
  t0=$((NOW - 4 * D))
  awk -v t0="$t0" 'BEGIN { for (i = 0; i < 3000; i++) printf "Q\t{\"account\": \"primary\", \"identity\": \"idA\", \"minutes\": 10080, \"t\": %d.5, \"pct\": %s}\n", t0 + i * 60, (i < 2000 ? "40.0" : "41.0") }'
  q primary idA 10080 "$((t0 + 600)).5" 40.0
  q primary idA 10080 "$((NOW - 9 * D))" 12.0
  q primary idA 10080 "$((NOW - 8 * D))" 12.0
  awk -v t0="$t0" 'BEGIN { for (i = 0; i < 500; i++) printf "Q\t{\"account\": \"primary\", \"identity\": \"idA\", \"minutes\": 300, \"t\": %d, \"pct\": %d}\n", t0 + i * 120, int(i / 100) * 10 }'
  for i in 0 1 2; do printf 'Q\t{"account": "dated", "identity": "idD", "minutes": 10080, "t": %s, "pct": 96.0, "r": %s}\n' "$((NOW - 2 * D + i * 300))" "$((NOW + D))"; done
  for i in 0 1 2 3 4 5; do q work null 10080 "$((NOW - 2 * D + i * 300))" 7.0; done
  printf 'A\t{"account": "work", "identity": "idB", "session": "cx1", "folder": "~", "h": %s, "tokens": 10}\n' "$(( (NOW - D) / 3600 * 3600 ))"
  printf 'H\t{"ts":"%s","mac":"w1","acct":"work","active":true,"w":30.0,"fable":10.0,"resetsAt":"%s"}\n' "$(iso $((NOW - 7200)))" "$(date -u -r $((NOW + 3 * D)) '+%Y-%m-%dT%H:%M:%S.642511+00:00')"
  printf 'H\t{"ts":"%s","mac":"w1","acct":"work","active":true,"w":31.0,"fable":null,"resetsAt":null}\n' "$(date -u -r $((NOW - 3600)) '+%Y-%m-%dT%H:%M:%S.25+00:00')"
  printf 'H\t{"ts":"2026-02-30T10:00:00Z","mac":"w1","acct":"work","active":true,"w":32.0,"resetsAt":"2026-02-31T10:00:00Z"}\n'
  printf 'H\t{"ts":"%s","mac":"w1","acct":"work","active":false,"w":33.0,"resetsAt":"%s"}\n' "$(date -u -r $((NOW - 1800)) '+%Y-%m-%dT%H:%M:%S+09:00')" "$(iso $((NOW + D)))"
  printf 'H\t{"ts":"%s","ev":"swap","mac":"w1","from":"work","to":"personal","by":"auto"}\n' "$(iso $((NOW - 5400)))"
  echo END
} > "$w1"
{
  printf 'M\tw2\nT\t%s\n' "$((NOW - 30))"
  q side idA 10080 "$((t0 + 100 * 60 + 30)).5" 40.0
  q side idA 10080 "$((t0 + 200 * 60 + 30)).5" 39.0
  q side idA 10080 "$((t0 + 2500 * 60)).5" 44.0
  printf 'H\t{"ts":"%s","mac":"w2","acct":"personal","active":true,"w":50.0,"resetsAt":"%s"}\n' "$(iso $((NOW - 600)))" "$(iso $((NOW + 2 * D)))"
  echo END
} > "$w2"

# Every Mac answers from these files, through a stand-in ssh (worker2 can be late).
mkdir -p "$HOME/bin2"
cat > "$HOME/bin2/ssh" <<EOF
#!/bin/bash
cat >/dev/null
case "\$*" in
  *worker1*) cat "$w1" ;;
  *worker2*) sleep "\${W2_LATE:-0}"; cat "$w2" ;;
esac
EOF
chmod +x "$HOME/bin2/ssh"
jq -n '{hosts: [{name: "worker1"}, {name: "worker2"}]}' > "$ST/fleet.json"
export PATH="$HOME/bin2:$PATH"

# 1 · the rows pass gives exactly what jq alone gives (its dates read the same way,
# every reading counted, then Huddle's own thinning: first and last of a flat stretch)
rows="$HOME/rows"
for f in "$w1:worker1" "$w2:worker2"; do awk -F '\t' -v m="${f##*:}" '$1 != "M" && $1 != "END" { print m "\t" $0 }' "${f%%:*}"; done > "$rows"
plain() { ( . "$SG"; _insights_rows() { cat; }; _insights_json "${1:-$rows}" 7 '{}' 0 ); }
fast() { ( . "$SG"; _insights_json "${1:-$rows}" 7 '{}' 0 ); }
thin='.codexQuota |= (group_by(.identity // ("profile:" + .account), .minutes) | map(sort_by(.t) | . as $s
  | [range(0; length) as $i | select($i == 0 or $i == ($s | length) - 1 or $s[$i - 1].pct != $s[$i].pct or $s[$i + 1].pct != $s[$i].pct) | $s[$i]])
  | add // [] | sort_by(.t, .identity // "", .account, .minutes))'
want="$(plain | jq -S "del(.generatedAt) | $thin")"
got="$(fast | jq -S "del(.generatedAt) | $thin")"
[ -n "$want" ] && [ "$want" = "$got" ] && pass || fail "the rows pass changes the answer" "$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | head -5)"
# A login named only on worker2, whose one reading sits inside worker1's flat stretch:
# jq names the login from its readings, so that one stays (and the name with it).
rows2="$HOME/rows2"
{ awk -F '\t' '$1 == "worker1"' "$rows"; printf 'worker2\t'; q side idA 10080 "$((t0 + 100 * 60 + 30)).5" 40.0; } > "$rows2"
want2="$(plain "$rows2" | jq -S "del(.generatedAt) | $thin")"
assert_eq "$(fast "$rows2" | jq -S "del(.generatedAt) | $thin")" "$want2" "a login seen only inside a flat stretch keeps its name"
assert_eq "$(printf '%s' "$want2" | jq -r '[.codexQuota[] | select(.identity == "idA") | .account] | unique | join(",")')" "side" "(the name there is the other Mac's)"
assert_eq "$(fast | jq -c '[.codexQuota[] | select(.account == "dated") | .r]')" "[$((NOW + D)),$((NOW + D))]" "readings with their week's reset are thinned too, and keep it"
n="$(fast | jq '.codexQuota | length')"
assert_le "$n" 40 "3,000 readings of two flat stretches come down to their ends"
assert_eq "$(fast | jq '[.codexQuota[] | select(.minutes == 10080 and .identity == "idA" and .pct == 39)] | length')" "1" "a different reading from the other Mac stays"
assert_eq "$(fast | jq '[.codexQuota[] | select(.account == "work") | .identity] | unique')" "$(printf '[\n  "idB"\n]')" "a profile's only identity fills in its readings"
assert_eq "$(fast | jq '[.codexQuota[] | select(.t < '"$((NOW - 7 * D))"')] | length')" "0" "readings before the window are left out"
assert_eq "$(fast | jq -c '[.accounts[] | select(.alias == "work") | .series[] | .r] | map(. != null)')" "[true,true,false]" "history dates read as jq reads them (30 Feb rolls over as there; an offset that isn't UTC is no time)"
assert_absent "$(fast)" '"_t"' "the dates read ahead don't show in the answer"
assert_eq "$(fast | jq '.swaps | length')" "1" "swaps keep their time"

# 2 · speed: a week of a reading every turn costs little more than none
many="$HOME/rows.many"
{ awk -F '\t' '$2 != "Q"' "$rows"
  awk -v t0="$((NOW - 6 * D))" 'BEGIN { for (i = 0; i < 60000; i++) printf "worker1\tQ\t{\"account\": \"primary\", \"identity\": \"idA\", \"minutes\": 10080, \"t\": %d.25, \"pct\": %d.0}\n", t0 + i * 8, int(i / 2000) }'; } > "$many"
ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
# Against jq alone on the same rows, on the same Mac at the same time (so a busy Mac
# slows both): the rows pass takes a quarter of it today; at half it has regressed.
timed() { local s e; s=$(ms); ( . "$SG"; [ "$2" = plain ] && _insights_rows() { cat; }; _insights_json "$1" 7 '{}' 0 ) > /dev/null; e=$(ms); echo $((e - s)); }
t_fast=$(timed "$many" fast); t_plain=$(timed "$many" plain)
assert_le "$(( t_fast * 2 ))" "$t_plain" "60,000 readings stay cheap (${t_fast} ms, jq alone ${t_plain} ms)"
assert_le "$( ( . "$SG"; _insights_json "$many" 7 '{}' 0 ) | jq '.codexQuota | length')" 70 "60,000 readings in 30 flat stretches send at most 2 each"

# 3 · --stream: a late Mac — the others first (a progress snapshot), then the answer
out="$(W2_LATE=4 "$SG" insights --days 7 --stream)"
lines="$(printf '%s\n' "$out" | grep -c .)"
[ "$lines" -ge 2 ] && pass || fail "a late Mac gives a progress snapshot before the answer" "$lines line(s)"
first="$(printf '%s\n' "$out" | head -n 1)"; last="$(printf '%s\n' "$out" | tail -n 1)"
assert_eq "$(printf '%s' "$first" | jq -r '.partial')" "true" "the snapshot says it is one"
assert_eq "$(printf '%s' "$first" | jq -c '[.macs[] | select(.name == "worker2") | .pending, .answered]')" "[true,false]" "the late Mac is pending in it"
assert_eq "$(printf '%s' "$first" | jq -c '[.macs[] | select(.name == "worker1") | .answered]')" "[true]" "a Mac that answered shows in it"
assert_eq "$(printf '%s' "$last" | jq -c '[.partial, (.macs | map(.answered) | all), (.macs | map(.pending) | any)]')" "[null,true,false]" "the last line is the whole answer"
assert_eq "$(jq -r '.partial' "$ST/cache/insights.7.json")" "null" "only the answer is kept as the cache"
assert_eq "$("$SG" insights --days 6 --stream | grep -c .)" "1" "a quick read gives one line, no snapshot"
# The late Mac's last answer stands in for it in the snapshot.
out="$(W2_LATE=4 "$SG" insights --days 7 --stream --fresh)"
assert_eq "$(printf '%s\n' "$out" | head -n 1 | jq -c '[.accounts[] | select(.alias == "personal") | .series | length]')" "[1]" "a pending Mac shows with its last answer"
# burn the same way (its rows are another kind; an empty answer is enough here)
printf 'M\tw1\nEND\n' > "$w1"; printf 'M\tw2\nEND\n' > "$w2"
out="$(W2_LATE=4 "$SG" burn --days 7 --stream)"
assert_eq "$(printf '%s\n' "$out" | head -n 1 | jq -c '[.partial, ([.macs[] | select(.name == "worker2") | .pending] | first)]')" "[true,true]" "burn: a late Mac gives a snapshot first"
assert_eq "$(printf '%s\n' "$out" | tail -n 1 | jq -c '[.partial, (.macs | map(.answered) | all)]')" "[null,true]" "burn: then the whole answer"
assert_eq "$(jq -r '.partial' "$ST/cache/burn.7.json")" "null" "burn: only the answer is kept"
assert_eq "$("$SG" burn --days 6 --stream | grep -c .)" "1" "burn: a quick read gives one line"
ls "$ST/cache/insights-macs" | grep -q '\.raw\.' && fail "a half-copied kept answer was left behind" || pass
rm -rf "$HOME"
finish
