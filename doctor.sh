#!/bin/bash
# doctor.sh — overclaude health check. Diagnoses the live install and prints the exact
# fix for each problem. Read-only, unless run with --fix: then it applies the SAFE
# repairs (reinstall drifted/missing kit files and hooks, reload a stopped auto-swap
# agent), offers the guided re-login for dead tokens when run in a terminal, and
# checks again. Sessions that need a restart are listed, never killed.
# macOS /bin/bash 3.2 compatible. Exit 0 = healthy (warnings allowed), 1 = a check failed.
set -u
DO_FIX=0
for a in "$@"; do [ "$a" = "--fix" ] && DO_FIX=1; done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_DIR="$HOME/.claude"
LOCALBIN="$HOME/.local/bin"
STATE_ROOT="$HOME/.claude-swap-backup"
SETTINGS="$CLAUDE_DIR/settings.json"
BEGIN_MARKER='# --- claude-swap integration (begin) ---'

FAILS=0
WARNS=0
ok()   { echo "  [ok]   $1"; }
warn() { WARNS=$((WARNS + 1)); echo "  [warn] $1"; [ -n "${2:-}" ] && echo "         fix: $2"; }
fail() { FAILS=$((FAILS + 1)); echo "  [FAIL] $1"; [ -n "${2:-}" ] && echo "         fix: $2"; }
# How to renew the account in use: swap-guard login refuses it, so it is renewed inside
# Claude Code; the memory watcher saves that /login into cswap by itself.
active_fix() {
  if [ -f "$STATE_ROOT/memwatch.off" ]; then
    echo "in Claude Code run /login and sign in as the same account, then run: cswap add"
  else
    echo "in Claude Code run /login and sign in as the same account. overclaude saves it within about 2 minutes (you'll get a notification); only if it says it couldn't: cswap add"
  fi
}
# --fix bookkeeping: which safe repairs the findings call for.
NEED_INSTALL=0; NEED_RELOAD=0; DEAD_SLOTS=""
case_fix() { case "${1:-}" in "overclaude install"*) NEED_INSTALL=1;; esac; }
_warn() { warn "$@"; case_fix "${2:-}"; }
_fail() { fail "$@"; case_fix "${2:-}"; }

echo "== overclaude doctor =="

# ---------------------------------------------------------------------------
echo "-- dependencies --"
if command -v jq >/dev/null 2>&1; then ok "jq $(jq --version 2>/dev/null)"; else _fail "jq not found" "brew install jq"; fi

VEND_VER=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$SCRIPT_DIR/vendor/claude-swap/pyproject.toml" 2>/dev/null | head -1)
CSWAP_BIN=$(command -v cswap 2>/dev/null || { [ -x "$LOCALBIN/cswap" ] && echo "$LOCALBIN/cswap"; })
if [ -z "$CSWAP_BIN" ]; then
  _fail "cswap not found" "overclaude install   (installs the bundled copy)"
else
  CSWAP_VER=$("$CSWAP_BIN" --version 2>/dev/null | awk '{print $NF}')
  if [ -n "$VEND_VER" ] && [ -n "$CSWAP_VER" ] && [ "$CSWAP_VER" != "$VEND_VER" ] &&
     [ "$(printf '%s\n%s\n' "$CSWAP_VER" "$VEND_VER" | sort -V | head -1)" = "$CSWAP_VER" ]; then
    _warn "cswap $CSWAP_VER is older than the bundled $VEND_VER (the kit is tested against $VEND_VER)" "overclaude install"
  else
    ok "cswap ${CSWAP_VER:-?} (bundled: ${VEND_VER:-?})"
  fi
fi

if command -v claude >/dev/null 2>&1; then
  CC_VER=$(claude --version 2>/dev/null | awk '{print $1}')
  # cswap refreshes the active login under Claude Code's own refresh lock, which
  # older versions don't take: the two could rotate the token past each other.
  case "$CC_VER" in
    [0-9]*.[0-9]*.[0-9]*)
      if [ "$(printf '%s\n%s\n' "$CC_VER" 2.1.218 | sort -V | head -n 1)" != 2.1.218 ]; then
        _warn "Claude Code $CC_VER is older than 2.1.218 — keepalive and swaps can log the active account out" "claude update"
      else
        ok "Claude Code $CC_VER"
      fi ;;
    *) ok "Claude Code ${CC_VER:-?}" ;;
  esac
else
  _warn "claude CLI not on PATH (fine if you only use the desktop/IDE app)"
fi

case ":$PATH:" in
  *":$LOCALBIN:"*) ok "$LOCALBIN is on PATH" ;;
  *) _warn "$LOCALBIN is not on PATH — swap-guard won't resolve in new shells" "add  export PATH=\"\$HOME/.local/bin:\$PATH\"  to ~/.zshrc" ;;
esac

# ---------------------------------------------------------------------------
echo "-- kit files (live vs this package) --"
check_file() { # check_file <payload-rel> <live-path>
  local src="$SCRIPT_DIR/$1" dst="$2"
  if [ ! -f "$dst" ]; then
    _fail "missing: $dst" "overclaude install"
  elif [ -f "$src" ] && ! cmp -s "$src" "$dst"; then
    if [ "$dst" -nt "$src" ]; then
      _warn "differs (live is newer — local edits?): $dst" "keep them, or restore with: overclaude install"
    else
      _warn "differs (live is older): $dst" "overclaude install"
    fi
  else
    ok "$dst"
  fi
}
check_file bin/overclaude-codex-continue "$LOCALBIN/overclaude-codex-continue"
check_file bin/overclaude-checkpoint "$LOCALBIN/overclaude-checkpoint"
check_file bin/overclaude-codex-probe "$LOCALBIN/overclaude-codex-probe"
check_file bin/overclaude-codex-pool "$LOCALBIN/overclaude-codex-pool"
check_file bin/swap-guard                   "$LOCALBIN/swap-guard"
check_file skills/swap/SKILL.md             "$CLAUDE_DIR/skills/swap/SKILL.md"
check_file skills/checkpoint/SKILL.md "$CLAUDE_DIR/skills/checkpoint/SKILL.md"
check_file skills/handoff/SKILL.md          "$CLAUDE_DIR/skills/handoff/SKILL.md"
check_file hooks/handoff-inject.sh          "$CLAUDE_DIR/hooks/handoff-inject.sh"
check_file hooks/ctx-watch.sh               "$CLAUDE_DIR/hooks/ctx-watch.sh"
check_file hooks/ctx-notify.sh              "$CLAUDE_DIR/hooks/ctx-notify.sh"
check_file statusline/statusline-command.sh "$CLAUDE_DIR/statusline-command.sh"

# ---------------------------------------------------------------------------
echo "-- settings.json --"
if [ ! -f "$SETTINGS" ]; then
  _fail "no $SETTINGS" "overclaude install"
elif ! jq -e . "$SETTINGS" >/dev/null 2>&1; then
  _fail "$SETTINGS is not valid JSON — Claude Code ignores it" "fix the syntax (backups: $SETTINGS.bak-*)"
else
  # Every hook the kit's fragment registers (so a new one is checked too), as
  # "<event>:<command without its bash/path prefix>"; the old list if it can't be read.
  FRAG="$SCRIPT_DIR/settings/settings-fragment.json"
  pairs=$(jq -r '.hooks | to_entries[] | .key as $ev | .value[]?.hooks[]?.command // empty
    | sub("^bash +"; "") | sub("^~/\\.claude/hooks/"; "") | sub("^~/\\.local/bin/"; "") | "\($ev):\(.)"' "$FRAG" 2>/dev/null)
  [ -n "$pairs" ] || pairs="SessionStart:handoff-inject.sh
UserPromptSubmit:ctx-watch.sh
Stop:ctx-notify.sh
UserPromptSubmit:swap-guard budget --hook
StopFailure:swap-guard ratelimit
StopFailure:swap-guard server-retry --hook
PostToolUseFailure:swap-guard loop-guard --hook
PostToolUse:swap-guard artifact-log
PostToolUse:swap-guard checkpoint --hook
PostToolUse:swap-guard burn-guard --hook
PreToolUse:swap-guard mem --gate"
  while IFS= read -r pair; do
    [ -n "$pair" ] || continue
    ev="${pair%%:*}"; hk="${pair#*:}"
    if jq -e --arg ev "$ev" --arg hk "$hk" '[.hooks[$ev][]?.hooks[]?.command // ""] | any(contains($hk))' "$SETTINGS" >/dev/null 2>&1; then
      ok "$ev hook → $hk"
    else
      _fail "$ev hook for $hk is not registered" "overclaude install"
    fi
  done <<EOF
$pairs
EOF
  if jq -e '[.hooks[]?[]?.hooks[]?.command // ""] | any(contains("swap-guard route-guard"))' "$SETTINGS" >/dev/null 2>&1; then
    _warn "a retired routing-guard hook is still registered (older version)" "overclaude install"
  fi
  sl=$(jq -r '.statusLine.command // ""' "$SETTINGS" 2>/dev/null)
  case "$sl" in
    *statusline-command.sh*) ok "statusLine → overclaude statusline" ;;
    "") _fail "no statusLine configured — context offers can't fire without its relay" "overclaude install" ;;
    *) _warn "statusLine is a different script ($sl) — handoff offers need the overclaude relay" "point statusLine.command at: bash ~/.claude/statusline-command.sh" ;;
  esac
fi

if [ -f "$CLAUDE_DIR/CLAUDE.md" ] && LC_ALL=C grep -qE $'^[ \t\r\v\f]*@ULTRACODE\\.md[ \t\r\v\f]*$' "$CLAUDE_DIR/CLAUDE.md"; then
  _warn "CLAUDE.md still imports @ULTRACODE.md, which overclaude no longer ships" "overclaude install"
fi

if [ -f "$HOME/.zshrc" ] && grep -qF "$BEGIN_MARKER" "$HOME/.zshrc"; then
  ok "~/.zshrc has the claude() relaunch wrapper"
else
  _warn "~/.zshrc lacks the claude() wrapper — handoff can't relaunch after Ctrl+D" "overclaude install"
fi

# ---------------------------------------------------------------------------
echo "-- accounts --"
if [ -n "$CSWAP_BIN" ] && command -v jq >/dev/null 2>&1; then
  list=$("$CSWAP_BIN" list --json 2>/dev/null)
  if [ -z "$list" ] || ! printf '%s' "$list" | jq -e . >/dev/null 2>&1; then
    _fail "cswap list --json failed" "run: cswap list   (to see the error)"
  else
    n=$(printf '%s' "$list" | jq '.accounts | length')
    if [ "$n" -eq 0 ]; then
      _warn "no accounts registered" "cswap add   (while logged in), then cswap alias 1 work"
    fi
    # A locked keychain hides every login: nothing is dead, so no re-login is offered. The
    # account in use then reads "no credentials", which is the lock too, not a lost login
    # (another account reads so only when its login really is missing).
    if printf '%s' "$list" | jq -e '[.accounts[]? | .usageStatus // "" | ascii_downcase | select(test("keychain.unavailable"))] | length > 0' >/dev/null; then
      KEYCHAIN_LOCKED=1
      if [ -n "${SSH_CONNECTION:-}" ]; then
        warn "the macOS keychain is locked in this SSH session, so the logins can't be read (normal over SSH; the logins are not lost)" "security unlock-keychain ~/Library/Keychains/login.keychain-db   (type this Mac's login password; no new Claude login needed)"
      else
        warn "the macOS keychain is locked, so Claude looks logged out here; the logins are not lost" "security unlock-keychain ~/Library/Keychains/login.keychain-db   (type this Mac's login password; no new Claude login needed. Run it in the terminal of the app Claude runs in, like T3's)"
      fi
      list=$(printf '%s' "$list" | jq -c '.accounts |= map((.active == true) as $a | if (.usageStatus // "" | ascii_downcase | test("keychain.unavailable") or (test("no.credentials") and $a)) then .usageStatus = ("not readable while the keychain is locked" + (if (.usageStatus // "" | test("no.credentials")) then "; check again after unlocking" else "" end)) else . end)')
    fi
    # \x1f, not tab: read collapses consecutive tabs, so an account without an alias
    # would shift every field left and hide its status.
    printf '%s' "$list" | jq -r '.accounts[] | [(.number|tostring), (.alias // ""), (.email // ""), (.usageStatus // ""), ((.active // false) | tostring)] | join("\u001f")' |
    while IFS=$'\x1f' read -r num alias email us act; do
      label="${alias:-${email%%@*}}"
      case "$(printf '%s' "$us" | tr '[:upper:]' '[:lower:]')" in
        *relogin*|*quarantin*|*invalid*|*revoked*|no_credentials)
          if [ "$act" = true ]; then
            echo "  [warn] account $num ($label, the account in use): token dead ($us)"
            echo "         fix: $(active_fix)"
          else
            echo "  [warn] account $num ($label): token dead ($us)"
            echo "         fix: swap-guard login $num   (a plain /login would kill the live account's token)"
          fi ;;
        *"keychain is locked"*) echo "  [--]   account $num ($label): $us" ;;
        *) echo "  [ok]   account $num ($label): ${us:-ok}" ;;
      esac
    done
    # The pipe ran in a subshell; recount dead tokens for the summary.
    dead=$(printf '%s' "$list" | jq '[.accounts[] | (.usageStatus // "" | ascii_downcase) | select(test("relogin|quarantin|invalid|revoked|no_credentials"))] | length')
    WARNS=$((WARNS + dead))
    # token_expired is transient (cswap retries the refresh itself) — never a re-login.
    # The active account is left out: swap-guard login refuses it (it is renewed inside Claude Code).
    DEAD_SLOTS=$(printf '%s' "$list" | jq -r '[.accounts[] | select((.active // false) | not) | select((.usageStatus // "" | ascii_downcase) | test("relogin|quarantin|invalid|revoked|no_credentials")) | .number | tostring] | join(" ")')
    if command -v claude >/dev/null 2>&1; then
      live_email=$(claude auth status 2>/dev/null | jq -r '.email // empty' 2>/dev/null)
      act_email=$(jq -r '(.activeAccountNumber|tostring) as $n | .accounts[$n].email // empty' "$STATE_ROOT/sequence.json" 2>/dev/null)
      if [ -n "$live_email" ] && [ -n "$act_email" ]; then
        if [ "$live_email" = "$act_email" ]; then
          ok "logged-in account matches cswap's active slot ($live_email)"
        else
          _warn "Claude Code is logged in as $live_email but cswap's active slot is $act_email" "swap-guard switch <slot>   (or /swap <alias>) to re-sync"
        fi
      fi
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Every login has a fixed end date (a refresh never moves it); only a new sign-in
# starts a new one. Read from the keychain by swap-guard (dates only, never the token).
echo "-- login end dates --"
lj=""
[ -x "$LOCALBIN/swap-guard" ] && command -v jq >/dev/null 2>&1 && lj=$("$LOCALBIN/swap-guard" logins --refresh 2>/dev/null)
if printf '%s' "$lj" | jq -e '.accounts | length > 0' >/dev/null 2>&1; then
  rows=$(printf '%s' "$lj" | jq -r '.accounts[] | [.slot, .label, (.active | tostring), (.endsAt // "" | tostring), (.secondsLeft // "" | tostring), .state] | map(tostring | gsub("[\u0000-\u001f\u007f]"; "")) | join("\u001f")')
  while IFS=$'\x1f' read -r num label act ends left st; do
    case "$num" in ''|*[!0-9]*) continue ;; esac
    case "$ends$left" in *[!0-9-]*) st=unknown ;; esac
    case "$ends" in ''|*[!0-9]*) st=unknown ;; esac
    if [ "$act" = true ]; then fix="$(active_fix)"; else fix="swap-guard login $num"; fi
    when=$(date -r "${ends:-0}" '+%a %b %-d %H:%M' 2>/dev/null)
    case "$st" in
      ended) warn "account $num ($label): login ended $when" "$fix" ;;
      critical|soon)
        if [ "$left" -ge 86400 ]; then lt="$((left / 86400))d $((left % 86400 / 3600))h"; else lt="$((left / 3600))h $((left % 3600 / 60))m"; fi
        warn "account $num ($label): login ends $when ($lt left)" "$fix" ;;
      ok) ok "account $num ($label): login ends $when ($((left / 86400)) days left)" ;;
      *) ok "account $num ($label): no end date recorded" ;;
    esac
  done <<EOF
$rows
EOF
else
  ok "no login end dates to check"
fi

# ---------------------------------------------------------------------------
echo "-- live sessions --"
if [ -d "$CLAUDE_DIR/sessions" ] && [ -f "$SETTINGS" ]; then
  set_m=$(stat -f %m "$SETTINGS" 2>/dev/null || echo 0)
  hook_m=$(stat -f %m "$CLAUDE_DIR/hooks/handoff-inject.sh" 2>/dev/null || echo 0)
  [ "$hook_m" -gt "$set_m" ] && set_m="$hook_m"
  stale=0; live=0
  for f in "$CLAUDE_DIR"/sessions/*.json; do
    [ -f "$f" ] || continue
    pid=$(jq -r '.pid // empty' "$f" 2>/dev/null)
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    kill -0 "$pid" 2>/dev/null || continue
    live=$((live + 1))
    started=$(jq -r '(.startedAt // 0) / 1000 | floor' "$f" 2>/dev/null)
    case "$started" in ''|*[!0-9]*) continue ;; esac
    [ "$started" -lt "$set_m" ] && stale=$((stale + 1))
  done
  if [ "$stale" -gt 0 ]; then
    _warn "$stale of $live live session(s) started before the hooks were last installed — they run the old hooks" "restart those sessions (hot-swap still works in them)"
  else
    ok "$live live session(s), all started after the last hook install"
  fi
fi

# ---------------------------------------------------------------------------
echo "-- statusline render --"
if [ -f "$CLAUDE_DIR/statusline-command.sh" ]; then
  out=$(echo '{"model":{"display_name":"doctor"},"workspace":{"current_dir":"'"$HOME"'"},"context_window":{"used_percentage":1}}' |
        SWAP_NO_REFRESH=1 bash "$CLAUDE_DIR/statusline-command.sh" 2>&1); rc=$?
  lines=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
  if [ "$rc" -eq 0 ] && [ "$lines" -ge 2 ]; then ok "renders ($lines lines)"; else _fail "statusline exited $rc / $lines line(s)" "bash -x ~/.claude/statusline-command.sh < /dev/null"; fi
fi

# ---------------------------------------------------------------------------
echo "-- state --"
if [ -d "$STATE_ROOT" ]; then
  arch=$(ls "$STATE_ROOT/handoff-archive" 2>/dev/null | wc -l | tr -d ' ')
  pend=$(ls "$STATE_ROOT"/handoff-pending-*.md 2>/dev/null | wc -l | tr -d ' ')
  art=$(du -sh "$STATE_ROOT/handoff-artifacts" 2>/dev/null | awk '{print $1}')
  ok "state dir: $arch archived handoff(s), $pend pending, artifact snapshots ${art:-0B}"
  cache="$STATE_ROOT/cache/usage.json"
  if [ -f "$cache" ]; then
    age=$(( $(date +%s) - $(stat -f %m "$cache") ))
    if [ "$age" -gt 1800 ]; then _warn "usage cache is $((age / 60)) min old — meters are stale" "cswap list   (refreshes it; check network/tokens if it stays old)"; else ok "usage cache fresh ($((age / 60)) min)"; fi
  fi
else
  _warn "no $STATE_ROOT yet" "cswap add"
fi
if [ -f "$HOME/Library/LaunchAgents/com.overclaude.autoswap.plist" ]; then
  if launchctl print "gui/$(id -u)/com.overclaude.autoswap" >/dev/null 2>&1; then
    last=$(tail -n 1 "$STATE_ROOT/auto.log" 2>/dev/null | jq -r '"\(.ts) \(.action)\(if .reason then " (" + (.reason|tostring) + ")" else "" end)"' 2>/dev/null)
    ok "auto-swap agent loaded${last:+ — last tick: $last}"
  else
    _warn "auto-swap plist exists but the agent is not loaded" "launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.overclaude.autoswap.plist   (or: swap-guard auto uninstall)"
    NEED_RELOAD=1
  fi
else
  ok "auto-swap agent not installed (optional: swap-guard auto install)"
fi
KA_PLIST="$HOME/Library/LaunchAgents/com.overclaude.keepalive.plist"
if [ -f "$KA_PLIST" ]; then
  if launchctl print "gui/$(id -u)/com.overclaude.keepalive" >/dev/null 2>&1; then
    last=$(tail -n 1 "$STATE_ROOT/keepalive.log" 2>/dev/null | jq -r '"\(.ts) \(.action)\(if (.dead // []) != [] then " (dead: " + (.dead | map(tostring) | join(",")) + ")" else "" end)"' 2>/dev/null)
    ok "keepalive agent loaded${last:+ — last tick: $last}"
  else
    _warn "keepalive plist exists but the agent is not loaded" "swap-guard keepalive on"
  fi
elif [ -f "$STATE_ROOT/keepalive.off" ]; then
  _warn "keepalive is off — an account you don't use for a while can lose its login" "swap-guard keepalive on"
else
  _warn "keepalive agent not installed" "swap-guard keepalive on"
fi
MW_PLIST="$HOME/Library/LaunchAgents/com.overclaude.memwatch.plist"
if [ -f "$MW_PLIST" ]; then
  if launchctl print "gui/$(id -u)/com.overclaude.memwatch" >/dev/null 2>&1; then
    last=$(jq -r '"\(.level), \(.usedPct // "?")% in use, swap \((.swapUsedMB // 0) / 1024 * 10 | round / 10) GB"' "$STATE_ROOT/cache/mem.json" 2>/dev/null)
    ok "memory watcher loaded${last:+ — memory: $last}"
  else
    _warn "memory watcher plist exists but the agent is not loaded" "swap-guard mem watch on"
  fi
elif [ -f "$STATE_ROOT/memwatch.off" ]; then
  echo "  [info] memory watcher is off (your choice). This also stops: saving a /login into cswap by itself,"
  echo "         this Mac's report for your other Macs between auto-swap ticks, and the background burn refresh."
  echo "         turn it back on: swap-guard mem watch on"
else
  _warn "memory watcher not installed" "swap-guard mem watch on"
fi
if [ -f "$STATE_ROOT/prewarm.on" ]; then
  ntok=$(jq 'length' "$STATE_ROOT/tokens.json" 2>/dev/null || echo 0)
  if [ -f "$STATE_ROOT/keepalive.off" ]; then _warn "idle-window pre-warm is on, but it runs inside keepalive, which is off" "swap-guard keepalive on"
  elif [ "${ntok:-0}" -eq 0 ] 2>/dev/null; then _warn "idle-window pre-warm is on, but no account has a long-lived token" "swap-guard token add <account>   (in a terminal)"
  else ok "idle-window pre-warm on ($ntok account(s) with a long-lived token)"; fi
fi
if [ -f "$STATE_ROOT/tokens.json" ]; then
  jq -r --argjson now "$(date +%s)" 'to_entries[] | "\(.key)\t\(((.value.expires - $now) / 86400) | floor)"' "$STATE_ROOT/tokens.json" 2>/dev/null |
  while IFS="$(printf '\t')" read -r acct days; do
    if [ "$days" -lt 0 ]; then echo "  [warn] long-lived token for $acct has expired"; echo "         fix: swap-guard token add '$acct'"
    elif [ "$days" -lt 30 ]; then echo "  [warn] long-lived token for $acct expires in $days days"; echo "         fix: swap-guard token add '$acct'"
    else echo "  [ok]   long-lived token for $acct ($days days left)"; fi
  done
  WARNS=$((WARNS + $(jq --argjson now "$(date +%s)" '[.[] | select(.expires - $now < 30 * 86400)] | length' "$STATE_ROOT/tokens.json" 2>/dev/null || echo 0)))
fi
if [ -f "$STATE_ROOT/instant-swap.off" ]; then
  _warn "instant swap on rate limit is OFF" "swap-guard auto instant on"
else
  last=$(grep '"source":"ratelimit"' "$STATE_ROOT/auto.log" 2>/dev/null | tail -n 1 | jq -r '"\(.ts | if type == "number" then todate else . end) \(.action)\(if .reason then " (" + .reason + ")" else "" end)"' 2>/dev/null)
  ok "instant swap on rate limit is on${last:+ — last: $last}"
fi

# ---------------------------------------------------------------------------
if jq -e '(.hosts // []) | length > 0' "$STATE_ROOT/fleet.json" >/dev/null 2>&1; then
  echo "-- fleet --"
  FC="$STATE_ROOT/cache/fleet.json"
  if [ ! -s "$FC" ]; then
    _warn "fleet registered but never checked" "swap-guard fleet status --text"
  else
    KV=$(cat "$STATE_ROOT/kit-version" 2>/dev/null)
    while IFS=$'\x1f' read -r name online kit dead; do
      [ -n "$name" ] || continue
      if [ "$online" != true ]; then _warn "$name: offline (no SSH answer at last check)" "ssh $name true   (then: swap-guard fleet status --text)"
      elif [ -z "$kit" ]; then _warn "$name: overclaude not installed" "on $name: pipx install overclaude && overclaude install"
      else
        # Each problem gets its own warning: a dead login must not hide an older kit.
        [ -n "$dead" ] && _warn "$name: dead login(s): $dead" "on $name: swap-guard login <slot>"
        [ -n "$KV" ] && [ "$kit" != "$KV" ] && _warn "$name: overclaude $kit (this Mac: $KV)" "on $name: overclaude update"
        if [ -z "$dead" ] && { [ -z "$KV" ] || [ "$kit" = "$KV" ]; }; then ok "$name: online, overclaude $kit"; fi
      fi
    done <<EOF
$(jq -r '.macs[] | select(.self | not) | [.name, (.online | tostring), (.kit // ""), ((.dead // []) | join(","))] | join("\u001f")' "$FC" 2>/dev/null)
EOF
  fi
fi

# ---------------------------------------------------------------------------
# Global instructions load into every session's context: CLAUDE.md plus the files it
# imports with "@path" lines (one level, the way they are usually written).
echo "-- instructions --"
CM="$HOME/.claude/CLAUDE.md"
if [ -f "$CM" ]; then
  total=$(wc -c < "$CM" | tr -d ' '); missing=""
  while IFS= read -r imp; do
    [ -n "$imp" ] || continue
    case "$imp" in /*) f="$imp";; "~/"*) f="$HOME/${imp#\~/}";; *) f="$HOME/.claude/$imp";; esac
    if [ -f "$f" ]; then total=$((total + $(wc -c < "$f" | tr -d ' ')))
    else missing="${missing:+$missing, }$imp"; fi
  done <<EOF
$(sed -n 's/^@\([^[:space:]]*\)[[:space:]]*$/\1/p' "$CM")
EOF
  kb=$((total / 1024)); tok=$((total / 4))
  if [ "$total" -gt "${OVERCLAUDE_INSTR_BUDGET:-40960}" ]; then
    _warn "global instructions are ${kb} KB (~${tok} tokens), loaded into every session" "trim ~/.claude/CLAUDE.md or the files it imports with @"
  else
    ok "global instructions ${kb} KB (~${tok} tokens, including @imports)"
  fi
  [ -z "$missing" ] || _warn "CLAUDE.md imports files that don't exist: $missing" "fix or remove those @ lines in ~/.claude/CLAUDE.md"
else
  ok "no global CLAUDE.md"
fi

# ---------------------------------------------------------------------------
echo "-- version --"
KIT_VER=$(cat "$STATE_ROOT/kit-version" 2>/dev/null)
LATEST=$(jq -r '.version // empty' "$STATE_ROOT/cache/latest-version.json" 2>/dev/null)
if [ -n "$KIT_VER" ] && [ -n "$LATEST" ] && [ "$KIT_VER" != "$LATEST" ] &&
   [ "$(printf '%s\n%s\n' "$KIT_VER" "$LATEST" | sort -V | tail -1)" = "$LATEST" ]; then
  _warn "overclaude $KIT_VER installed; $LATEST is available" "overclaude update"
else
  ok "overclaude ${KIT_VER:-?}${LATEST:+ (latest: $LATEST)}"
fi

# ---------------------------------------------------------------------------
if [ "$DO_FIX" -eq 1 ]; then
  echo
  echo "== fixing =="
  fixed=0
  if [ "$NEED_INSTALL" -eq 1 ]; then
    echo "  [..] reinstalling kit files, hooks and settings (backups are kept)"
    bash "$SCRIPT_DIR/install.sh" >/dev/null 2>&1 && echo "  [+] reinstalled" || echo "  [!] install.sh failed — run: overclaude install"
    fixed=1
  fi
  if [ "$NEED_RELOAD" -eq 1 ]; then
    # It may have been stopped on purpose: background switching flips every session,
    # so only restart it on an explicit yes.
    if [ -t 0 ] && [ -t 1 ]; then
      printf '  the auto-swap agent is installed but stopped. Start it again? [y/N] '
      read -r yn
      case "$yn" in y|Y|yes)
        launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.overclaude.autoswap.plist" 2>/dev/null &&
          { echo "  [+] auto-swap agent reloaded"; fixed=1; } || echo "  [!] could not reload the auto-swap agent";;
      esac
    else
      echo "  [ ] auto-swap agent stopped: start it with /swap auto on, or remove it with /swap auto off"
    fi
  fi
  for slot in $DEAD_SLOTS; do
    if [ -t 0 ] && [ -t 1 ]; then
      printf '  account %s needs a re-login (opens a browser). Do it now? [y/N] ' "$slot"
      read -r yn
      case "$yn" in y|Y|yes) "$LOCALBIN/swap-guard" login "$slot" && fixed=1;; esac
    else
      echo "  [ ] account $slot: run in a terminal: swap-guard login $slot"
    fi
  done
  if [ "$fixed" -eq 1 ]; then
    echo
    echo "== re-checking =="
    exec bash "$0"
  fi
  echo "  nothing doctor can fix automatically."
fi

echo
if [ "$FAILS" -gt 0 ]; then
  echo "doctor: $FAILS failure(s), $WARNS warning(s)."
  exit 1
fi
if [ "$WARNS" -gt 0 ]; then echo "doctor: healthy — $WARNS warning(s)."; else echo "doctor: healthy."; fi
exit 0
