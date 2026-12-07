#!/usr/bin/env bash
# Claude Code status line - two-line layout
#
# Line 1: model (effort) | dir (branch*) | 💬 N (agents running) | account ↻ weekly reset
# Line 2: ctx bar | 5h bar | week bar | Fable bar  (10-char bars, one line;
#         5h is left out when the plan has no 5-hour window, e.g. Ultra)
# Line 3+: one compact line per OTHER cswap account (limits + weekly reset)
#
# 🧠 Fable 5 (hi) | 📁 myproject (master*) | 💬 3 | 👤 work [1/2] ↻ Thu Oct 9 23:59 (1d 6h)
# ctx [████░░░░░░] 42% | 5h [███████░░░] 71% | week [██░░░░░░░░] 18% | Fable [███████░░░] 73%
# ↳ personal [2] 5h 10% · week 85% · Fable 100% ↻ Thu Oct 9 17:59 (1d 1h)

input=$(cat)

# Every field this script reads from stdin, in ONE jq pass (a jq run costs 5-10 ms and
# the line is drawn again and again). Fields are joined by \x1f, which no value keeps.
IFS=$'\x1f' read -r model_name effort_level cwd ctx_used ctx_remaining relay_session_id relay_model \
  in_win in_tok five_hour seven_day no_five_hour in_week_reset in_tp <<SLEOF
$(printf '%s' "$input" | jq -r '[
    (.model.display_name // "Claude"), (.effort.level // ""), (.workspace.current_dir // .cwd // ""),
    (.context_window.used_percentage // ""), (.context_window.remaining_percentage // ""),
    (.session_id // ""), (.model.id // ""), (.context_window.context_window_size // ""),
    (.context_window.current_usage // null
      | if type == "object" then ((.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)) else "" end),
    (.rate_limits.five_hour.used_percentage // ""), (.rate_limits.seven_day.used_percentage // ""),
    (if (.rate_limits | type == "object") and (.rate_limits.five_hour == null) then "1" else "" end),
    (.rate_limits.seven_day.resets_at // null | if type == "number" then floor | tostring else "" end),
    (.transcript_path // "")
  ] | map(tostring | gsub("[\u001f\n\r]"; "")) | join("\u001f")' 2>/dev/null)
SLEOF

# --- Context window usage ---
# Prefer the pre-calculated used_percentage; fall back to 100 - remaining_percentage;
# leave empty (renders as "n/a") if neither is available (e.g. before first API response).
if [ -z "$ctx_used" ] || [ "$ctx_used" = "null" ]; then
  if [ -n "$ctx_remaining" ] && [ "$ctx_remaining" != "null" ]; then
    ctx_used=$(awk -v r="$ctx_remaining" 'BEGIN { printf "%.4f", 100 - r }')
  fi
fi

# --- Handoff context relay (claude-swap integration) ---
# Publish this session's context usage to ~/.claude-swap-backup/ctx/<session_id>.json
# so the ctx-watch/ctx-notify hooks can see it (hooks get no context_window data).
# Zero stdout/stderr, atomic write, never affects rendering. NEVER calls cswap.
# The session's model id rides along: hooks get no model field, and the routing
# guard needs to know what an un-annotated subagent would inherit.
relay_model=$(printf '%s' "$relay_model" | tr -cd 'A-Za-z0-9._-')
relay_pct=""
case "$ctx_used" in
  '' | null) relay_pct="null" ;;                                  # before the first response
  *[!0-9.]* | *.*.* | .* | *.) relay_pct="" ;;                     # not a plain JSON number: skip
  *) relay_pct="$ctx_used" ;;
esac
# Auto-compact window: a session started with `claude --autocompact N` compacts at N tokens,
# not at the model's full window, so the handoff offers (ctx-watch, ctx-notify) measure against
# N. Claude Code gives the statusline only the full window, so N comes from the claude
# process's own arguments (the statusline runs under it). OVERCLAUDE_AUTOCOMPACT overrides (tests).
relay_acw=""
if [ -n "$relay_pct" ] && [ "$relay_pct" != null ]; then
  relay_acw="${OVERCLAUDE_AUTOCOMPACT:-}"
  if [ -z "$relay_acw" ]; then
    p="$PPID"
    for _ in 1 2 3 4; do
      case "$p" in '' | *[!0-9]* | 0 | 1) break ;; esac
      a=$(ps -o args= -p "$p" 2>/dev/null)
      case "$a" in
        *--autocompact*) relay_acw=$(printf '%s\n' "$a" | sed -nE 's/.*--autocompact[ =]0*([1-9][0-9]*[kKmM]?)([ ].*)?$/\1/p'); break ;;
      esac
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    done
  fi
  relay_acw="${relay_acw#"${relay_acw%%[!0]*}"}"   # no leading zeros (bash would read them as octal)
  case "$relay_acw" in
    [1-9]*[kK] | [1-9][kK]) n="${relay_acw%?}"; case "$n" in *[!0-9]*) relay_acw="" ;; *) relay_acw=$(( n * 1000 )) ;; esac ;;
    [1-9]*[mM] | [1-9][mM]) n="${relay_acw%?}"; case "$n" in *[!0-9]*) relay_acw="" ;; *) relay_acw=$(( n * 1000000 )) ;; esac ;;
  esac
  case "$relay_acw" in '' | *[!0-9]*) relay_acw="" ;; esac
  win="$in_win"
  # The current context size: what's in the window now (input + cache creation + cache reads).
  tok="$in_tok"
  case "$win" in '' | *[!0-9]*) relay_acw="" ;; esac
  case "$tok" in '' | *[!0-9]* | 0) relay_acw="" ;; esac
  if [ -n "$relay_acw" ] && [ "$relay_acw" -gt 0 ] && [ "$relay_acw" -lt "$win" ]; then
    relay_pct=$(awk -v t="$tok" -v w="$relay_acw" 'BEGIN { p = t * 100 / w; if (p > 100) p = 100; printf "%.2f", p }')
  fi
fi
# A null pct is still published when the model is known, so hooks reading the relay know the
# session model from the first turn (ctx-watch ignores a null pct).
if [ -n "$relay_session_id" ] && [ -n "$relay_pct" ] && { [ "$relay_pct" != null ] || [ -n "$relay_model" ]; }; then
  case "$relay_session_id" in
    */* | *..*) : ;; # unsafe as a filename: skip
    *)
      relay_dir="$HOME/.claude-swap-backup/ctx"
      {
        mkdir -p "$relay_dir" &&
          printf '{"pct":%s,"ts":%s,"model":"%s"}' "$relay_pct" "$(date +%s)" "$relay_model" \
            > "$relay_dir/$relay_session_id.json.tmp.$$" &&
          mv "$relay_dir/$relay_session_id.json.tmp.$$" "$relay_dir/$relay_session_id.json"
        # Keep the live session's .state mtime fresh too: it is only written on
        # threshold transitions, so without this it could age past the prune
        # window while the session is still alive (resetting hysteresis).
        [ -f "$relay_dir/$relay_session_id.state" ] && touch "$relay_dir/$relay_session_id.state"
        # Age-based prune: only when the dir grows past 50 entries, and only
        # files idle >2 days (live relays are rewritten every ~10s, never hit).
        [ "$(ls "$relay_dir" 2>/dev/null | wc -l)" -gt 50 ] &&
          find "$relay_dir" \( -name '*.json' -o -name '*.state' \) -mtime +2 -delete
      } >/dev/null 2>&1 || true
      ;;
  esac
fi

# --- Usage meters: 5h / week / scoped "Fable" ---
# Primary source: cswap's usage cache for the ACTIVE account. stdin's
# rate_limits describe whichever account served this session's LAST response —
# wrong right after a swap and frozen in idle sessions. The cache is
# per-account-correct the moment a swap lands, and the debounced async
# refresher below requests a poll when a subscription observation nears expiry.
# stdin values remain the fallback when the cache is missing/corrupt.
fable_pct=""
no_fable=""
# no_five_hour (read above): stdin carries rate_limits but no five_hour window at all -> same meaning.
usage_age=""
week_reset_epoch=""
fable_seq="${SWAP_SEQ_JSON:-$HOME/.claude-swap-backup/sequence.json}"
fable_cache="${SWAP_USAGE_JSON:-$HOME/.claude-swap-backup/cache/usage.json}"
if command -v jq >/dev/null 2>&1 && [ -r "$fable_seq" ] && [ -r "$fable_cache" ]; then
  fable_slot=$(jq -r '(.activeAccountNumber // empty) | tostring' "$fable_seq" 2>/dev/null) || fable_slot=""
  if [ -n "$fable_slot" ] && [ "$fable_slot" != "null" ]; then
    cache_vals=$(jq -r --arg n "$fable_slot" '
      .accounts[$n].lastGood as $g
      | [(($g.five_hour.pct // "") | tostring),
         (($g.seven_day.pct // "") | tostring),
         ((first($g.scoped[]? | select(.name == "Fable") | .pct) // "") | tostring),
         (($g.seven_day.resets_at // "")
            | if type == "string" and test("(Z|\\+00:00)$")
              then (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z")
                    | try (fromdateiso8601 | floor | tostring) catch "")
              else "" end)]
      | join("\t")' "$fable_cache" 2>/dev/null) || cache_vals=""
    c5=$(printf '%s' "$cache_vals" | cut -f1)
    c7=$(printf '%s' "$cache_vals" | cut -f2)
    cf=$(printf '%s' "$cache_vals" | cut -f3)
    week_reset_epoch=$(printf '%s' "$cache_vals" | cut -f4)
    # Cache wins when it has a value: per-account-correct beats per-response-stale.
    case "$c5" in ''|null) : ;; *) five_hour="$c5" ;; esac
    # Cache answered for this account but has no 5h value: the plan has no window.
    [ -n "$cache_vals" ] && { [ -z "$c5" ] || [ "$c5" = "null" ]; } && no_five_hour=1
    case "$c7" in ''|null) : ;; *) seven_day="$c7" ;; esac
    case "$cf" in ''|null) : ;; *) fable_pct="$cf" ;; esac
    # A week reading but no Fable entry: this account has no Fable bucket (U34).
    { [ -z "$cf" ] || [ "$cf" = "null" ]; } && [ -n "$c7" ] && [ "$c7" != "null" ] && no_fable=1
    cache_mtime=$(stat -f %m "$fable_cache" 2>/dev/null)
    case "$cache_mtime" in ''|*[!0-9]*) : ;; *) usage_age=$(( $(date +%s) - cache_mtime )) ;; esac
  fi
fi

# Weekly reset fallback: stdin's rate_limits.seven_day.resets_at (epoch seconds).
if [ -z "$week_reset_epoch" ]; then
  week_reset_epoch="$in_week_reset"
fi

# Shared per-account refresh gate; it starts cswap asynchronously and respects
# cswap's poll plans and backoff. The route decision itself remains read-only.
# swap-guard does nothing within 20 s of the last request (its .usage-refresh.at stamp),
# so that stamp is checked here first: no swap-guard start (~30 ms) on most renders.
if [ -z "${SWAP_NO_REFRESH:-}" ]; then
  refresh_sg="${SWAP_GUARD_CMD:-$HOME/.local/bin/swap-guard}"
  refresh_at=$(cat "$HOME/.claude-swap-backup/cache/.usage-refresh.at" 2>/dev/null)
  case "$refresh_at" in '' | *[!0-9]*) refresh_at=0 ;; esac
  refresh_now=$(date +%s)
  if [ "$refresh_at" -le 0 ] || [ $(( refresh_now - refresh_at )) -ge 20 ] || [ "$refresh_at" -gt "$refresh_now" ]; then
    [ -x "$refresh_sg" ] && "$refresh_sg" usage-refresh </dev/null >/dev/null 2>&1
  fi
fi

# ANSI styles
RESET=$'\033[0m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
GREEN=$'\033[32m'
YELLOW=$'\033[33m'
RED=$'\033[31m'

BAR_WIDTH=10

# render_bar <label> <percentage-or-empty>  -- prints inline, no trailing newline
render_bar() {
  local label="$1"
  local pct="$2"

  if [ -z "$pct" ] || [ "$pct" = "null" ]; then
    local empty_bar=""
    [ "$BAR_WIDTH" -gt 0 ] && empty_bar=$(printf '░%.0s' $(seq 1 "$BAR_WIDTH"))
    printf "%s%s [%s] n/a%s" "$DIM" "$label" "$empty_bar" "$RESET"
    return
  fi

  local pct_int
  pct_int=$(awk -v p="$pct" 'BEGIN {
    v = int(p + 0.5);
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    print v
  }')

  local color="$GREEN"
  if [ "$pct_int" -ge 80 ]; then
    color="$RED"
  elif [ "$pct_int" -ge 50 ]; then
    color="$YELLOW"
  fi

  local filled=$(( pct_int * BAR_WIDTH / 100 ))
  local empty=$(( BAR_WIDTH - filled ))

  local filled_bar=""
  local empty_bar=""
  [ "$filled" -gt 0 ] && filled_bar=$(printf '█%.0s' $(seq 1 "$filled"))
  [ "$empty" -gt 0 ] && empty_bar=$(printf '░%.0s' $(seq 1 "$empty"))

  printf "%s [%s%s%s%s] %d%%" "$label" "$color" "$filled_bar" "$empty_bar" "$RESET" "$pct_int"
}

# --- cswap account segment (claude-swap integration) ---
# Primary source: ~/.claude-swap-backup/sequence.json .activeAccountNumber
#   -> "👤 <alias-or-email-localpart> [<n>/<total>]"
# Cross-check ~/.claude.json .oauthAccount.emailAddress: mismatch -> "👤 <email> ?"
# sequence.json missing/corrupt -> "👤 <email>"; no email either / no jq -> empty.
# NEVER calls cswap (token-refresh side effects). Test hooks (unset in production):
# SWAP_CLAUDE_JSON / SWAP_SEQ_JSON.
swap_account_segment() {
  local claude_json="${SWAP_CLAUDE_JSON:-$HOME/.claude.json}"
  local seq_json="${SWAP_SEQ_JSON:-$HOME/.claude-swap-backup/sequence.json}"
  local email="" slot="" acct_email="" acct_alias="" total="" label=""

  command -v jq >/dev/null 2>&1 || return 0        # no jq: emit nothing

  # claude.json email: cross-check source and fallback rendering
  if [ -r "$claude_json" ]; then
    email=$(jq -r '.oauthAccount.emailAddress // empty' "$claude_json" 2>/dev/null) || email=""
  fi

  # Primary: activeAccountNumber from sequence.json
  if [ -r "$seq_json" ]; then
    local resolved
    resolved=$(jq -r '
      ((.activeAccountNumber // empty) | tostring) as $n
      | (.accounts // {}) as $a
      | ($a | length) as $total
      | $a[$n] as $acct
      | if $acct == null then empty
        else "\($n)\t\($acct.email // "")\t\($acct.alias // "" | tostring)\t\($total)"
        end
    ' "$seq_json" 2>/dev/null) || resolved=""
    if [ -n "$resolved" ]; then
      slot=$(printf '%s' "$resolved" | cut -f1)
      acct_email=$(printf '%s' "$resolved" | cut -f2)
      acct_alias=$(printf '%s' "$resolved" | cut -f3)
      total=$(printf '%s' "$resolved" | cut -f4)
      [ "$acct_alias" = "null" ] && acct_alias=""
    fi
  fi

  if [ -n "$slot" ] && [ -n "$acct_email" ] && [ -n "$total" ]; then
    # Cross-check: live login vs sequence.json's idea of the active account
    if [ -n "$email" ] && [ "$email" != "$acct_email" ]; then
      printf '👤 %s ?' "$email"
      return 0
    fi
    label="$acct_alias"
    [ -n "$label" ] || label="${acct_email%%@*}"
    printf '👤 %s [%s/%s]' "$label" "$slot" "$total"
    return 0
  fi

  # Fallback: sequence.json missing/corrupt/unusable -> email only, else nothing
  [ -n "$email" ] || return 0
  printf '👤 %s' "$email"
}
# --- end cswap account segment ---

# --- Weekly reset segment: "↻ Thu Oct 9 23:59 (1d 6h)" in local time ---
# Appended to the account segment. A reset time already in the past means the
# cached numbers predate the reset (refresh pending / token dead): dim marker.
week_reset_segment() {
  local e="$week_reset_epoch" now left d h m when
  case "$e" in ''|*[!0-9]*) return 0 ;; esac
  now=$(date +%s)
  left=$(( e - now ))
  if [ "$left" -le 0 ]; then
    printf '%s↻ week reset — refreshing%s' "$DIM" "$RESET"
    return 0
  fi
  when=$(date -r "$e" '+%a %b %-d %H:%M' 2>/dev/null) || return 0
  d=$(( left / 86400 )); h=$(( left % 86400 / 3600 )); m=$(( left % 3600 / 60 ))
  if [ "$d" -gt 0 ]; then left="${d}d ${h}h"
  elif [ "$h" -gt 0 ]; then left="${h}h ${m}m"
  else left="${m}m"; fi
  printf '↻ %s %s(%s)%s' "$when" "$DIM" "$left" "$RESET"
}

# --- Line 3: the OTHER accounts' limits (one line each; omitted with 1 account) ---
# "↳ personal [1] 5h 10% · week 85% · Fable 100% ↻ Thu Oct 9 17:59 (1d 1h)"
# Same cswap cache as the meters. An inactive account consumes nothing, so a
# window whose reset time has passed is genuinely back at 0% — shown as such.
# Dead token (cswap lastError invalid_grant / auth strikes) -> "⚠ needs login".
# A window the account has no reading for is left out (5h on some plans, Fable on
# accounts without that bucket); an account with no reading at all says so once.
# Cached numbers older than 15 min get a dim "(Nm old)".
# fmt_pct <pct> -> colored integer percentage (same thresholds as the bars)
fmt_pct() {
  local v
  v=$(awk -v p="$1" 'BEGIN { v = int(p + 0.5); if (v < 0) v = 0; if (v > 100) v = 100; print v }')
  if [ "$v" -ge 80 ]; then printf '%s%d%%%s' "$RED" "$v" "$RESET"
  elif [ "$v" -ge 50 ]; then printf '%s%d%%%s' "$YELLOW" "$v" "$RESET"
  else printf '%s%d%%%s' "$GREEN" "$v" "$RESET"; fi
}
# fmt_left <seconds> -> "1d 6h" / "3h 12m" / "8m"
fmt_left() {
  local l="$1" d h m
  d=$(( l / 86400 )); h=$(( l % 86400 / 3600 )); m=$(( l % 3600 / 60 ))
  if [ "$d" -gt 0 ]; then printf '%dd %dh' "$d" "$h"
  elif [ "$h" -gt 0 ]; then printf '%dh %dm' "$h" "$m"
  else printf '%dm' "$m"; fi
}
# --- login end dates (swap-guard logins) ---
# Every login has a fixed end date (a refresh never moves it). Within 3 days of it:
# "⚠ login ends 2d 4h" (red inside a day); past it: "⚠ login ended". A render only
# reads the cache; a background `swap-guard logins --refresh` keeps it under an hour old.
login_ends=""
load_login_ends() {
  local st="$HOME/.claude-swap-backup" cache sg="$HOME/.local/bin/swap-guard" m lock
  command -v jq >/dev/null 2>&1 || return 0
  cache="$st/cache/logins.json"; m=$(stat -f %m "$cache" 2>/dev/null || echo 0)
  if [ $(( $(date +%s) - m )) -ge 3600 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ]; then
    lock="$st/cache/logins.lock"
    if [ -z "$(find "$lock" -mmin -10 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" logins --refresh >/dev/null 2>&1 & )
    fi
  fi
  login_ends=$(jq -r '.accounts[]? | select(.endsAt != null) | "\(.slot) \(.endsAt)"' "$cache" 2>/dev/null) || login_ends=""
}
load_login_ends 2>/dev/null
# login_warn <slot> -> "" or a colored warning
login_warn() {
  local e l
  e=$(printf '%s\n' "$login_ends" | awk -v s="$1" '$1 == s { print $2; exit }')
  case "$e" in ''|*[!0-9]*) return 0 ;; esac
  l=$(( e - $(date +%s) ))
  if [ "$l" -le 0 ]; then printf '%s⚠ login ended%s' "$RED" "$RESET"
  elif [ "$l" -lt 86400 ]; then printf '%s⚠ login ends %s%s' "$RED" "$(fmt_left "$l")" "$RESET"
  elif [ "$l" -lt 259200 ]; then printf '%s⚠ login ends %s%s' "$YELLOW" "$(fmt_left "$l")" "$RESET"
  fi
}
other_accounts_lines() {
  local seq_json="${SWAP_SEQ_JSON:-$HOME/.claude-swap-backup/sequence.json}"
  local cache="${SWAP_USAGE_JSON:-$HOME/.claude-swap-backup/cache/usage.json}"
  local now rows label slot p5 r5 p7 r7 pf rf dead fetched seg part lw out=""
  command -v jq >/dev/null 2>&1 && [ -r "$seq_json" ] || return 0
  [ -r "$cache" ] || cache=/dev/null
  now=$(date +%s)
  rows=$(jq -r -n --slurpfile s "$seq_json" --slurpfile c "$cache" '
    def ep: if type == "string" and test("(Z|\\+00:00)$")
            then (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z")
                  | try (fromdateiso8601 | floor | tostring) catch "")
            else "" end;
    def s: if . == null then "" else tostring end;
    ($s[0] // {}) as $seq | (($c[0] // {}).accounts // {}) as $acc
    | (($seq.activeAccountNumber // "") | tostring) as $active
    | ($seq.sequence // ($seq.accounts // {} | keys | map(tonumber? // .)))[]
    | tostring as $n
    | select($n != $active)
    | ($seq.accounts[$n] // {}) as $a | ($acc[$n] // {}) as $u | ($u.lastGood // {}) as $g
    | (first($g.scoped[]? | select(.name == "Fable")) // {}) as $f
    | [ (($a.alias // "") | s | if . == "" then (($a.email // "?") | split("@")[0]) else . end),
        $n,
        ($g.five_hour.pct | s), ($g.five_hour.resets_at | ep),
        ($g.seven_day.pct | s), ($g.seven_day.resets_at | ep),
        ($f.pct | s), ($f.resets_at | ep),
        (if ($u.lastError // "") == "invalid_grant" or (($u.authDeadStrikes // 0) > 0) then "1" else "" end),
        ($u.fetchedAt // "" | s | sub("\\..*"; "")) ]
    | join("\u001f")' 2>/dev/null) || return 0
  [ -n "$rows" ] || return 0
  # \x1f, not tab: read collapses consecutive whitespace delimiters (empty fields).
  while IFS=$'\x1f' read -r label slot p5 r5 p7 r7 pf rf dead fetched; do
    [ -n "$slot" ] || continue
    seg="↳ ${BOLD}${label}${RESET} [${slot}]"
    # window <name> <pct> <reset-epoch>: passed reset -> 0% (inactive = unused)
    local wins=""
    for part in "5h|$p5|$r5" "week|$p7|$r7" "Fable|$pf|$rf"; do
      local nm="${part%%|*}" rest="${part#*|}" pc re
      pc="${rest%%|*}"; re="${rest#*|}"
      case "$re" in ''|*[!0-9]*) : ;; *) [ "$re" -le "$now" ] && pc=0 ;; esac
      if [ -z "$pc" ] || [ "$pc" = "null" ]; then
        # No 5-hour window on this plan (e.g. Ultra), no Fable bucket: leave it out.
        [ "$nm" = "week" ] || continue
        wins="${wins:+$wins ·} ${DIM}${nm} n/a${RESET}"
      else
        wins="${wins:+$wins ·} ${nm} $(fmt_pct "$pc")"
      fi
    done
    seg="$seg$wins"
    case "$r7" in
      ''|*[!0-9]*) : ;;
      *) if [ "$r7" -gt "$now" ]; then
           seg="$seg ↻ $(date -r "$r7" '+%a %b %-d %H:%M') ${DIM}($(fmt_left $(( r7 - now ))))${RESET}"
         fi ;;
    esac
    if [ -n "$dead" ]; then seg="$seg ${RED}⚠ needs login${RESET}"
    else lw=$(login_warn "$slot"); [ -n "$lw" ] && seg="$seg $lw"; fi
    # "⏳ use first": at least 30% of its week left, resetting within a day and before
    # the active account's week — use it now or that room is lost (swap-guard forecast).
    case "$r7" in
      ''|*[!0-9]*) : ;;
      *) if [ -z "$dead" ] && [ -z "${lw:-}" ] && [ "$r7" -gt "$now" ] && [ $(( r7 - now )) -lt 86400 ] &&
            awk -v p="${p7:-100}" 'BEGIN { exit !(p + 0 <= 70) }' &&
            { [ -z "${week_reset_epoch:-}" ] || [ "$r7" -lt "$week_reset_epoch" ]; }; then
           seg="$seg ${YELLOW}⏳ use first${RESET}"
         fi ;;
    esac
    case "$fetched" in
      ''|*[!0-9]*) [ -z "$p7$p5" ] && seg="$seg ${DIM}(no usage data)${RESET}" ;;
      *) [ $(( now - fetched )) -gt 900 ] && seg="$seg ${DIM}($(fmt_left $(( now - fetched ))) old)${RESET}" ;;
    esac
    out="${out}${seg}"$'\n'
  done <<< "$rows"
  printf '%s' "$out"
}

# --- Line 1: model (effort) | dir (branch*) | 💬 N | account ---

model_seg="$model_name"
if [ -n "$effort_level" ] && [ "$effort_level" != "null" ]; then
  # Short effort names keep line 1 narrow: lo, med, hi, xhi, max.
  case "$effort_level" in
    low) effort_short=lo;; medium) effort_short=med;; high) effort_short=hi;;
    xhigh) effort_short=xhi;; *) effort_short="$effort_level";;
  esac
  model_seg="$model_name ($effort_short)"
fi

# Directory segment shows just the folder name ("myproject", not "~/Documents/myproject");
# plain "~" when the session is at $HOME itself.
if [ "$cwd" = "$HOME" ]; then
  dir="~"
else
  dir="${cwd##*/}"
fi
segment_dir="$dir"
if [ -n "$cwd" ] && git -C "$cwd" --no-optional-locks rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cwd" --no-optional-locks branch --show-current 2>/dev/null)
  if [ -z "$branch" ]; then
    branch=$(git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null)
  fi
  if [ -n "$branch" ]; then
    dirty=""
    if [ -n "$(git -C "$cwd" --no-optional-locks status --porcelain 2>/dev/null)" ]; then
      dirty="*"
    fi
    segment_dir="$dir ($branch$dirty)"
  fi
fi

# Count live Claude Code sessions. Primary source: Claude Code's own registry,
# ~/.claude/sessions/<pid>.json, counting only pids that are still a running
# `claude` (guards against stale files and pid reuse). A bare `pgrep -x claude`
# over-counts: helpers such as `claude --chrome-native-host` share the name.
# Fallback (no registry): pgrep, minus those helpers. Floor of 1 (this session).
session_count=0
sess_dir="${SWAP_SESSIONS_DIR:-$HOME/.claude/sessions}"
sess_pids=""
for f in "$sess_dir"/*.json; do
  [ -e "$f" ] || continue
  p="${f##*/}"; p="${p%.json}"
  # Digits only, and within macOS's pid range: one bad id makes ps print nothing.
  case "$p" in ''|*[!0-9]*|??????*) continue ;; esac
  sess_pids="$sess_pids${sess_pids:+,}$p"
done
if [ -n "$sess_pids" ]; then
  session_count=$(ps -o comm= -p "$sess_pids" 2>/dev/null | awk '{n=split($0,a,"/")} a[n]=="claude"' | wc -l | tr -d '[:space:]')
elif command -v pgrep >/dev/null 2>&1; then
  # -a: macOS pgrep otherwise skips its own ancestors, i.e. this very session.
  session_count=$(pgrep -a -lf -x '(.*/)?claude( .*)?' 2>/dev/null | grep -vc -- '--chrome-native-host')
fi
case "$session_count" in
  ''|*[!0-9]*) session_count=0 ;;
esac
if [ "$session_count" -lt 1 ]; then
  session_count=1
fi
# "💬 2": the open Claude sessions on this Mac, as an icon and a number.
segment_sessions="💬 $session_count"

# This Mac: CPU in use (all cores), memory in use, and, only while memory is tight,
# swap past 1 GB in brackets: "mem 61% (3.6G)"
# (swap-guard mem's cache; the memwatch agent refreshes it every minute, and without
# it a render refreshes it in the background at most once a minute). It sits on line 2,
# after the limit meters and before the spend.
# Dim when fine; CPU turns yellow from 85%; memory gets a yellow ⚠ when tight and a
# red ⚠ … ! when critical. SWAP_HIDE_MEM=1 hides memory, SWAP_HIDE_CPU=1 hides CPU.
mem_segment() {
  local st="$HOME/.claude-swap-backup" cache sg="$HOME/.local/bin/swap-guard" now m lock
  { [ -z "${SWAP_HIDE_MEM:-}" ] || [ -z "${SWAP_HIDE_CPU:-}" ]; } && command -v jq >/dev/null 2>&1 || return 0
  cache="$st/cache/mem.json"; now=$(date +%s); m=$(stat -f %m "$cache" 2>/dev/null || echo 0)
  if [ $(( now - m )) -ge 90 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ]; then
    lock="$st/cache/mem.lock"
    if [ -z "$(find "$lock" -mmin -1 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" mem >/dev/null 2>&1 & )
    fi
  fi
  # A sample older than 10 minutes says nothing about now.
  [ -s "$cache" ] && [ $(( now - m )) -lt 600 ] || return 0
  jq -r --arg y "$YELLOW" --arg r "$RED" --arg d "$DIM" --arg x "$RESET" \
     --arg hm "${SWAP_HIDE_MEM:-}" --arg hc "${SWAP_HIDE_CPU:-}" '
    def gb: "\((. / 1024 * 10 | round) / 10)G";
    ("mem " + (if .usedPct == null then "?" else "\(.usedPct)%" end)
     + (if (.level // "ok") != "ok" and (.swapUsedMB // 0) >= 1024 then " (\(.swapUsedMB | gb))" else "" end)) as $t
    | (if $hm != "" then null
       elif .level == "critical" then "\($r)⚠ \($t) !\($x)"
       elif .level == "warn" then "\($y)⚠ \($t)\($x)"
       else "\($d)\($t)\($x)" end) as $mem
    | (if $hc != "" or .cpuPct == null then null
       elif .cpuPct >= 85 then "\($y)cpu \(.cpuPct)%\($x)"
       else "\($d)cpu \(.cpuPct)%\($x)" end) as $cpu
    | [$cpu, $mem] | map(select(. != null)) | join("\($d) · \($x)")' "$cache" 2>/dev/null
}
mem_seg=$(mem_segment 2>/dev/null) || mem_seg=""

# Agents this session has running right now: subagents whose record
# (<transcript>/subagents/agent-*.meta.json) is not marked finished and whose
# transcript moved in the last hour (a crashed one never gets marked), plus workflow
# agents written to in the last 2 minutes.
# Shown after the session count, "💬 2 (5)" (not bold), only when there is one. SWAP_HIDE_AGENTS=1 hides it.
agents_segment() {
  local tp dir n=0 f
  [ -z "${SWAP_HIDE_AGENTS:-}" ] || return 0
  tp="$in_tp"
  dir="${tp%.jsonl}/subagents"
  [ -n "$tp" ] && [ -d "$dir" ] || return 0
  # Workflow agents are never marked finished, so for them "running" = written to in
  # the last 2 minutes (a live agent's transcript keeps growing).
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      */subagents/workflows/*) [ -n "$(find "$f" -mmin -2 2>/dev/null)" ] && n=$(( n + 1 )) ;;
      *) grep -q '"finished":true' "${f%.jsonl}.meta.json" 2>/dev/null || n=$(( n + 1 )) ;;
    esac
  done <<EOF
$(find "$dir" -name 'agent-*.jsonl' -mmin -60 2>/dev/null)
EOF
  [ "$n" -gt 0 ] || return 0
  printf '(%d)' "$n"
}
agents_seg=$(agents_segment 2>/dev/null) || agents_seg=""

# Order: this session (model), where (folder, sessions), then the account
# together with its weekly reset.
# Every piece of line 1 leads with an icon: 🧠 model, 📁 folder, 💬 sessions (and running
# agents in brackets), 👤 account.
line1="${BOLD}🧠 ${model_seg}${RESET}"
line1="$line1 | ${BOLD}📁 ${segment_dir}${RESET} | ${BOLD}${segment_sessions}${RESET}"
# Running agents: plain (not bold) after the session count.
[ -n "$agents_seg" ] && line1="$line1 ${agents_seg}"

account_seg=$(swap_account_segment 2>/dev/null) || account_seg=""
if [ -n "$account_seg" ]; then
  line1="$line1 | ${BOLD}${account_seg}${RESET}"
  reset_seg=$(week_reset_segment 2>/dev/null) || reset_seg=""
  [ -n "$reset_seg" ] && line1="$line1 ${reset_seg}"
  active_slot=$(jq -r '.activeAccountNumber // empty' "${SWAP_SEQ_JSON:-$HOME/.claude-swap-backup/sequence.json}" 2>/dev/null) || active_slot=""
  if [ -n "$active_slot" ]; then
    lw=$(login_warn "$active_slot" 2>/dev/null) || lw=""
    [ -n "$lw" ] && line1="$line1 ${lw}"
  fi
fi

# --- Line 2: usage bars, all on one line ---
# The 5h bar is left out when the account has no 5-hour window: plans without
# one (Ultra) report five_hour as null. Unknown usage (no cache, no response yet)
# still renders "5h n/a" like week/Fable.
line2="$(render_bar "ctx" "$ctx_used")"
if [ -z "$five_hour" ] && [ -n "$no_five_hour" ]; then :
else line2="$line2 | $(render_bar "5h" "$five_hour")"; fi
line2="$line2 | $(render_bar "week" "$seven_day")"
[ -z "$fable_pct" ] && [ -n "$no_fable" ] || line2="$line2 | $(render_bar "Fable" "$fable_pct")"
# Honest-staleness marker: if the usage cache is >10 min old despite the
# refresher (cswap gone, network down), say so instead of showing stale
# numbers as if they were live.
if [ -n "$usage_age" ] && [ "$usage_age" -gt 600 ]; then
  line2="$line2 ${DIM}(usage $((usage_age / 60))m old)${RESET}"
fi

# Spend: what the last 7 days of usage would cost at API prices, and how many times
# the plan price that is. `swap-guard spend` refreshes the cache in the background
# at most every 15 minutes; a render only reads it. SWAP_HIDE_SPEND=1 hides it.
spend_segment() {
  local st="$HOME/.claude-swap-backup" cache sg="$HOME/.local/bin/swap-guard" now m lock
  [ -z "${SWAP_HIDE_SPEND:-}" ] && command -v jq >/dev/null 2>&1 || return 0
  cache="$st/cache/spend.json"; now=$(date +%s); m=$(stat -f %m "$cache" 2>/dev/null || echo 0)
  if [ $(( now - m )) -ge 900 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ]; then
    lock="$st/cache/spend.lock"
    if [ -z "$(find "$lock" -mmin -15 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" spend --days 7 >/dev/null 2>&1 & )
    fi
  fi
  [ -s "$cache" ] || return 0
  jq -r '
    def money: if . >= 1000 then "$\((. / 100 | round) / 10)k" else "$\(. | round)" end;
    select((.usd // 0) > 0)
    | "💵 \(.usd | money)/\(.days)d" + (if .ratio != null then " · \(.ratio)× plan" else "" end)' "$cache" 2>/dev/null
}
spend_seg=$(spend_segment 2>/dev/null) || spend_seg=""
# This Mac (CPU, memory) sits after the limit meters and before the spend.
[ -n "$mem_seg" ] && line2="$line2 | ${mem_seg}"
[ -n "$spend_seg" ] && line2="$line2 | ${DIM}${spend_seg}${RESET}"

# Run-out warning: at this pace every account's week runs out within a day
# (swap-guard forecast, refreshed in the background every 5 minutes; a render only
# reads its cache). SWAP_HIDE_FORECAST=1 hides it.
forecast_segment() {
  local st="$HOME/.claude-swap-backup" cache sg="$HOME/.local/bin/swap-guard" now m lock out
  [ -z "${SWAP_HIDE_FORECAST:-}" ] && command -v jq >/dev/null 2>&1 || return 0
  cache="$st/cache/forecast.json"; now=$(date +%s); m=$(stat -f %m "$cache" 2>/dev/null || echo 0)
  if [ $(( now - m )) -ge 300 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ]; then
    lock="$st/cache/forecast.lock"
    if [ -z "$(find "$lock" -mmin -5 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" forecast >/dev/null 2>&1 & )
    fi
  fi
  out=$(jq -r '.week.runsOutAt // empty' "$cache" 2>/dev/null)
  case "$out" in ''|*[!0-9]*) return 0 ;; esac
  [ "$out" -gt $(( now - 900 )) ] && [ $(( out - now )) -lt 86400 ] || return 0
  printf '⚠ all accounts run out ~%s' "$(date -r "$out" '+%a %H:%M')"
}
fc_seg=$(forecast_segment 2>/dev/null) || fc_seg=""
[ -n "$fc_seg" ] && line2="$line2 | ${RED}${fc_seg}${RESET}"

printf "%s\n" "$line1"
printf "%s\n" "$line2"
# SWAP_HIDE_OTHERS=1 hides the other-accounts line(s).
if [ -z "${SWAP_HIDE_OTHERS:-}" ]; then
  others=$(other_accounts_lines 2>/dev/null) || others=""
  [ -n "$others" ] && printf "%s\n" "$others"
fi

# Codex lines: the sibling CLI's own limits (overcodex), one per Codex home with a
# session in the last 8 days. A background `swap-guard codex-usage` refreshes the
# cache at most every 2 minutes; a render only reads it. SWAP_HIDE_CODEX=1 hides.
codex_lines() {
  local st="$HOME/.claude-swap-backup" cache sg="$HOME/.local/bin/swap-guard" now m lock rows
  [ -z "${SWAP_HIDE_CODEX:-}" ] && command -v jq >/dev/null 2>&1 || return 0
  cache="$st/cache/codex-usage.json"; now=$(date +%s)
  m=$(stat -f %m "$cache" 2>/dev/null || echo 0)
  if [ $(( now - m )) -ge 120 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ] && { [ -d "$HOME/.codex" ] || [ -d "$HOME/.codex-accounts" ]; }; then
    lock="$st/cache/codex-usage.lock"
    if [ -z "$(find "$lock" -mmin -1 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" codex-usage --refresh >/dev/null 2>&1 & )
    fi
  fi
  [ -s "$cache" ] || return 0
  local primary_label
  primary_label=$(plutil -extract primaryCodexDisplayName raw -o - "$HOME/Library/Preferences/local.huddle.app.plist" 2>/dev/null) || primary_label=codex
  rows=$(jq -r --arg primary "${primary_label:-codex}" --argjson now "$now" '
    .[]? | select((.windows | length) > 0)
    | . as $h
    | [ (if .name == "primary" then $primary elif (.name | startswith("codex-")) then .name else "codex-" + .name end),
        # "label|pct|reset" per window, shortest first (5h before week, as the Claude lines).
        (.windows | sort_by(.windowMinutes // 0)
         | map(.label + "|" + (if .resetsAt != null and .resetsAt <= $now then "0"
                               else ((.pct // 0) | tostring) end)) | join(";")),
        ((.windows as $w | (($w | map(select(.label == "week")) | first) // $w[0])).resetsAt // "" | tostring),
        (($now - (.asOf // $now)) | tostring),
        (if .limitReached != null then "1" else "" end) ]
    | join("\u001f")' "$cache" 2>/dev/null) || return 0
  [ -n "$rows" ] || return 0
  local name wins reset age hit seg
  while IFS=$'\x1f' read -r name wins reset age hit; do
    [ -n "$name" ] || continue
    # Styled like the other-account lines: bold name, each window coloured by fmt_pct.
    seg="↳ ${BOLD}${name}${RESET}"
    local w first=1
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      [ "$first" -eq 1 ] || seg="$seg ·"
      seg="$seg ${w%%|*} $(fmt_pct "${w#*|}")"; first=0
    done <<WEOF
$(printf '%s' "$wins" | tr ';' '\n')
WEOF
    case "$reset" in ''|*[!0-9]*) : ;; *) [ "$reset" -gt "$now" ] &&
      seg="$seg ↻ $(date -r "$reset" '+%a %b %-d %H:%M') ${DIM}($(fmt_left $(( reset - now ))))${RESET}" ;; esac
    [ -n "$hit" ] && seg="$seg ${RED}⚠ limit reached${RESET}"
    case "$age" in ''|*[!0-9]*) : ;; *) [ "$age" -gt 3600 ] && seg="$seg ${DIM}($(fmt_left "$age") old)${RESET}" ;; esac
    printf '%s\n' "$seg"
  done <<EOF
$rows
EOF
}
cdx=$(codex_lines 2>/dev/null) || cdx=""
[ -n "$cdx" ] && printf "%s\n" "$cdx"

# Grok readings are user-observed dashboard snapshots; never infer a reset to zero.
grok_lines() {
  local cache="$HOME/.claude-swap-backup/cache/grok-usage.json" now rows name pct reset age estimated seg
  [ -z "${SWAP_HIDE_GROK:-}" ] && [ -s "$cache" ] || return 0
  now=$(date +%s)
  rows=$(jq -r --argjson now "$now" '
    .[]? | select(type == "object") | . as $r
    | first((.windows // [])[] | select(.id == "weekly" and (.pct | type) == "number")) as $w
    | select($w != null)
    | [(if (.name // "primary") == "primary" then "grok" else "grok:" + .name end),
       ($w.pct | tostring), ($w.resetsAt // "" | tostring),
       (if (.asOf | type) == "number" then ([$now - .asOf, 0] | max | tostring) else "" end), ($w.estimatedReset // false | tostring)] | join("\u001f")' "$cache" 2>/dev/null) || return 0
  [ -n "$rows" ] || return 0
  while IFS=$'\x1f' read -r name pct reset age estimated; do
    [ -n "$name" ] || continue
    seg="↳ ${BOLD}${name}${RESET} week $(fmt_pct "$pct")"
    local stamp epoch
    stamp=$(printf '%s' "$reset" | sed -E 's/\.[0-9]+//; s/Z$/+0000/; s/([+-][0-9]{2}):([0-9]{2})$/\1\2/')
    if [ -n "$stamp" ] && epoch=$(date -j -f '%Y-%m-%dT%H:%M:%S%z' "$stamp" +%s 2>/dev/null); then
      local approx=""
      [ "$estimated" = true ] && approx="~"
      seg="$seg ↻ ${approx}$(date -r "$epoch" '+%a %b %-d %H:%M')"
      if [ "$epoch" -gt "$now" ]; then
        seg="$seg ${DIM}($(fmt_left $(( epoch - now ))))${RESET}"
      else
        seg="$seg ${DIM}(reset passed)${RESET}"
      fi
    else
      seg="$seg ${DIM}↻ reset unknown${RESET}"
    fi
    case "$age" in ''|*[!0-9]*) seg="$seg ${DIM}(age unknown)${RESET}" ;; *) [ "$age" -gt 3600 ] && seg="$seg ${DIM}($(fmt_left "$age") old)${RESET}" ;; esac
    printf '%s\n' "$seg"
  done <<EOF
$rows
EOF
}
grk=$(grok_lines 2>/dev/null) || grk=""
[ -n "$grk" ] && printf "%s\n" "$grk"

# Fleet line: only once other Macs are registered (swap-guard fleet add). A
# background `swap-guard fleet status` refreshes the cache at most every 10
# minutes; a render only reads it, so it never waits on SSH. SWAP_HIDE_FLEET=1 hides.
fleet_line() {
  local st="$HOME/.claude-swap-backup" cache sg="$HOME/.local/bin/swap-guard" now m lock
  [ -z "${SWAP_HIDE_FLEET:-}" ] && command -v jq >/dev/null 2>&1 || return 0
  jq -e '(.hosts // []) | length > 0' "$st/fleet.json" >/dev/null 2>&1 || return 0
  cache="$st/cache/fleet.json"; now=$(date +%s); m=$(stat -f %m "$cache" 2>/dev/null || echo 0)
  if [ $(( now - m )) -ge 600 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ]; then
    lock="$st/cache/fleet.lock"
    if [ -z "$(find "$lock" -mmin -10 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" fleet status >/dev/null 2>&1 & )
    fi
  fi
  [ -s "$cache" ] || return 0
  jq -r --argjson now "$now" --arg dim "$DIM" --arg red "$RED" --arg reset "$RESET" '
    (.macs // []) as $m | [$m[] | select(.online)] as $on
    | "↳ fleet \($on | length)/\($m | length) macs · \([$on[].sessions // 0] | add // 0) sessions"
      + ([$on[] | select(.busy > 0)] | if length > 0 then " (\([.[].busy] | add) busy)" else "" end)
      + ([$m[] | select(.online | not) | .name] | if length > 0 then " · \($dim)offline: \(join(", "))\($reset)" else "" end)
      + ([$on[] | select((.dead // []) | length > 0) | .name] | if length > 0 then " \($red)⚠ needs login on \(join(", "))\($reset)" else "" end)
      + (($now - (.checkedAt // $now)) as $age | if $age > 1800 then " \($dim)(\($age / 60 | floor)m old)\($reset)" else "" end)' "$cache" 2>/dev/null
}
flt=$(fleet_line 2>/dev/null) || flt=""
[ -n "$flt" ] && printf "%s\n" "$flt"

# Update badge: a newer overclaude is on PyPI. The check itself runs in the
# background at most once a day (swap-guard version-check); a render only reads
# its cache, so the statusline never waits on the network.
update_line() {
  local st="$HOME/.claude-swap-backup" cache kit latest checked now lock sg="$HOME/.local/bin/swap-guard"
  [ -z "${OVERCLAUDE_NO_UPDATE_CHECK:-}" ] && command -v jq >/dev/null 2>&1 || return 0
  cache="$st/cache/latest-version.json"
  kit=$(cat "$st/kit-version" 2>/dev/null); [ -n "$kit" ] || return 0
  now=$(date +%s)
  checked=$(jq -r '.checkedAt // 0' "$cache" 2>/dev/null)
  case "$checked" in ''|*[!0-9]*) checked=0 ;; esac
  if [ $(( now - checked )) -ge 86400 ] && [ -z "${SWAP_NO_REFRESH:-}" ] && [ -x "$sg" ]; then
    lock="$st/cache/version-check.lock"
    # One background check per 5 minutes at most, however many sessions render.
    if [ -z "$(find "$lock" -mmin -5 2>/dev/null)" ]; then
      mkdir -p "$st/cache" && touch "$lock" && ( "$sg" version-check >/dev/null 2>&1 & )
    fi
  fi
  latest=$(jq -r '.version // empty' "$cache" 2>/dev/null)
  [ -n "$latest" ] && [ "$latest" != "$kit" ] || return 0
  [ "$(printf '%s\n%s\n' "$kit" "$latest" | sort -V | tail -1)" = "$latest" ] || return 0
  if command -v overclaude >/dev/null 2>&1; then
    printf '%s⬆ overclaude %s available · overclaude update%s\n' "$DIM" "$latest" "$RESET"
  else   # a git checkout install has no CLI
    printf '%s⬆ overclaude %s available · git pull && ./install.sh%s\n' "$DIM" "$latest" "$RESET"
  fi
}
upd=$(update_line 2>/dev/null) || upd=""
[ -n "$upd" ] && printf "%s\n" "$upd"
exit 0
