#!/bin/bash
# The collector prices its rows in perl (price.pl). It must give exactly what the plain
# awk pass below gives, which it replaced for speed: each call once with its most
# output, every model, speed and size class at the table's price, on the account of the
# moment.
. "$(dirname "$0")/lib.sh"
new_home
. "$SG"
T="$HOME/t"; mkdir -p "$T"
awk 'index($0, "cat > \"$LSD/price.pl\"") == 1 { f = 1; next } f && /^PL$/ { exit } f' "$SG" > "$T/price.pl"
assert_le 40 "$(wc -l < "$T/price.pl" | tr -d ' ')" "price.pl is in the collector"
start=1700000000

plain() { # plain <rows by time> <switches>
  awk -F '\t' -v start="$start" -v swf="$2" "$SPEND_PRICE_AWK"'
  BEGIN { ns = 0; while ((getline l < swf) > 0) { split(l, p, " "); st[ns] = p[1]; se[ns] = p[2]; ns++ } }
  $2 >= start && $1 != "" {
    id = $1
    if (!(id in seen) || $8 > o[id]) {
      if (!(id in seen)) { order[++nid] = id; seen[id] = 1; ts[id] = $2 }
      mdl[id] = $3; i[id] = $4; c5[id] = $5; c1[id] = $6; cr[id] = $7; o[id] = $8; spd[id] = $9; ses[id] = $10
    }
  }
  END {
    k = 0
    for (n = 1; n <= nid; n++) {
      id = order[n]; m = mdl[id]
      if (m == "<synthetic>") continue
      r = price(m, spd[id], i[id] + c5[id] + c1[id] + cr[id]); if (r == "") continue
      split(r, pr, " ")
      usd = (i[id] * pr[1] + o[id] * pr[2] + c5[id] * pr[3] + c1[id] * pr[4] + cr[id] * pr[5]) / 1e6
      while (k < ns && st[k] <= ts[id]) { cur = se[k]; k++ }
      a = (cur == "") ? "?" : cur
      fam = (m ~ /fable|mythos/) ? "fable" : (m ~ /opus/) ? "opus" : (m ~ /sonnet/) ? "sonnet" : (m ~ /haiku/) ? "haiku" : "other"
      key = int(ts[id] / 3600) * 3600 "\t" a "\t" ses[id] "\t" fam
      u[key] += usd; c[key]++; tk[key] += i[id] + c5[id] + c1[id] + cr[id] + o[id]
    }
    for (key in u) printf "R\t%s\t%.5f\t%d\t%d\n", key, u[key], c[key], tk[key]
  }' "$1"
}
fast() { PRICE_AWK="$SPEND_PRICE_AWK" perl "$T/price.pl" "$start" "$2" "$T/ask" < "$1"; }
same() { assert_eq "$(fast "$1" "$2" | LC_ALL=C sort | cksum)" "$(plain "$1" "$2" | LC_ALL=C sort | cksum)" "$3"; }

# 1 · 6,000 rows: every model of the table and some it does not have, both speeds, calls
# repeated with more, less and equal output, sizes around the 100,000 line, no session,
# no id, before the period
awk -v s="$start" 'BEGIN {
  srand(7); n = split("claude-fable-5-2 claude-fable-5-1-20261001 claude-mythos-5 claude-opus-5-5 claude-opus-5 claude-opus-4-6 claude-opus-4-20250514 claude-sonnet-5-5 claude-sonnet-5 claude-sonnet-4-5 claude-haiku-5-5 claude-haiku-4-5 claude-3-5-haiku-20241022 <synthetic> gpt-9 unknown", m, " ")
  for (k = 0; k < 6000; k++) {
    big = int(rand() * 4); cr = (big == 0) ? 99990 + int(rand() * 20) : int(rand() * 250000)
    printf "%s\t%d\t%s\t%d\t%d\t%d\t%d\t%d\t%s\t%s\n", (rand() < 0.01 ? "" : "msg" int(rand() * 3500)), s - 5000 + int(rand() * 400000), m[1 + int(rand() * n)],
      (big == 0 ? 0 : int(rand() * 900)), (big == 0 ? 0 : int(rand() * 9000)), (big == 0 ? 0 : int(rand() * 3000)), cr, int(rand() * 40) * 50, (rand() < 0.2 ? "fast" : "standard"), (rand() < 0.05 ? "" : "s" int(rand() * 12)) } }' |
  sort -t "$(printf '\t')" -k2,2n > "$T/rows"
awk -v s="$start" 'BEGIN { print 0, "first@example.com"; for (t = s; t < s + 400000; t += 37000) print t, "a" (++i % 3) "@example.com" }' > "$T/sw"
assert_le 500 "$(plain "$T/rows" "$T/sw" | wc -l | tr -d ' ')" "the plain pass has rows to compare"
same "$T/rows" "$T/sw" "every row as the plain pass gives it"
: > "$T/none"
same "$T/rows" "$T/none" "no switch known: the account is ?"
assert_eq "$(fast "$T/none" "$T/sw")" "" "no rows, no answer"

# 2 · the size line comes from the table, so a new one there is followed
SPEND_PRICE_AWK="$(printf '%s' "$SPEND_PRICE_AWK" | sed 's/tot > 100000/tot > 180000/')"
same "$T/rows" "$T/sw" "a moved size line in the price table"
rm -rf "$HOME"
finish
