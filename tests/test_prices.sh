#!/bin/bash
# The API price table: each model at its own published price (a newer Fable must not
# fall through to an older Fable's price), and Codex models priced by exact name.
. "$(dirname "$0")/lib.sh"
SRC="$(dirname "$0")/../bin/swap-guard"
awkfn="$(sed -n "/^SPEND_PRICE_AWK='/,/^'/p" "$SRC" | sed '1d;$d')"
p() { awk -v m="$1" -v sp="${2:-standard}" "$awkfn"' BEGIN { print price(m, sp, 1000) }'; }
assert_eq "$(p claude-fable-5-2)" "8 40 10 16 0.20" "Fable 5.2 at its own price"
assert_eq "$(p claude-fable-5-1)" "10 50 12.5 20 0.25" "Fable 5.1"
assert_eq "$(p claude-fable-5)" "10 50 12.5 20 1.00" "Fable 5"
assert_eq "$(p claude-fable-5-20261101)" "10 50 12.5 20 1.00" "a dated Fable 5 id is not Fable 5.2"
assert_eq "$(p claude-fable-5-2-20261201)" "8 40 10 16 0.20" "a dated Fable 5.2 id"
assert_eq "$(p claude-opus-5-5)" "4 20 5 8 0.20" "Opus 5.5"
assert_eq "$(p claude-sonnet-5-5)" "2 10 2.5 4 0.10" "Sonnet 5.5"
assert_eq "$(p claude-opus-4-6)" "5 25 6.25 10 0.50" "Opus 4.6"
py="$(sed -n '/^CODEX_PRICES = {/,/}$/p' "$SRC")"
c() { python3 -c "$py"'
import sys; print(CODEX_PRICES.get(sys.argv[1]))' "$1"; }
assert_eq "$(c gpt-6.3-astra)" "(8.0, 0.4, 40.0)" "gpt-6.3-astra"
assert_eq "$(c gpt-6.2-astra)" "(8.0, 0.4, 40.0)" "gpt-6.2-astra"
assert_eq "$(c gpt-6-astra)" "(10.0, 1.0, 50.0)" "gpt-6-astra"
assert_eq "$(c gpt-5.6-sol)" "(5.0, 0.5, 30.0)" "gpt-5.6-sol"
assert_eq "$(c gpt-6-luna)" "(0.1, 0.01, 0.5)" "gpt-6-luna"
finish
