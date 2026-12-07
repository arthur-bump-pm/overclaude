# --- claude-swap integration (begin) ---
# swap-guard is installed to ~/.local/bin — ensure it is on PATH.
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
# The panic switch from any terminal: the same checks, log and notification as /swap
# (raw last resort when even that fails: cswap switch <account>).
alias swap='swap-guard switch'
claude() {
  # A handoff/restart relaunch keeps only these flags of the first launch (with their
  # value, as "--flag X" or "--flag=X"): --model --permission-mode --effort --add-dir
  # --autocompact, and --dangerously-skip-permissions. A prompt, -p, --resume… are dropped.
  local -a keep
  local a want=""
  for a in "$@"; do
    if [ -n "$want" ]; then keep+=("$want" "$a"); want=""; continue; fi
    case "$a" in
      --model|--permission-mode|--effort|--add-dir|--autocompact) want="$a" ;;
      --model=*|--permission-mode=*|--effort=*|--add-dir=*|--autocompact=*|--dangerously-skip-permissions) keep+=("$a") ;;
    esac
  done
  command claude "$@"
  local rc=$?
  local f ttl=600   # the handoff package's window too (PENDING_TTL in handoff-inject.sh)
  f=$(swap-guard path flag --cwd "$PWD" 2>/dev/null) || return $rc
  while [ -f "$f" ]; do
    local mode sid created fcwd now
    mode=$(jq -r '.mode // empty' "$f" 2>/dev/null)
    sid=$(jq -r '.sessionId // empty' "$f" 2>/dev/null)
    created=$(jq -r '.created // 0' "$f" 2>/dev/null)
    fcwd=$(jq -r '.cwd // empty' "$f" 2>/dev/null)
    rm -f "$f"
    case "$created" in ''|*[!0-9]*) created=0 ;; esac
    now=$(date +%s)
    if [ "$fcwd" != "$PWD" ]; then
      echo "overclaude: a relaunch was asked for in another folder, so it was skipped." >&2
      break
    fi
    if [ $((now - created)) -gt $ttl ]; then
      if [ "$mode" = restart ] && [ -n "$sid" ]; then
        echo "overclaude: the restart waited more than 10 minutes, so it was skipped. To continue: claude --resume $sid" >&2
      else
        echo "overclaude: the handoff waited more than 10 minutes, so no new session was opened. Run claude here and type /handoff restore to load it." >&2
      fi
      break
    fi
    # Say which flags of the first launch come along, so the new session's setup is no surprise.
    if [ ${#keep[@]} -gt 0 ] && { [ "$mode" = handoff ] || { [ "$mode" = restart ] && [ -n "$sid" ]; }; }; then
      echo "overclaude: relaunching with ${keep[*]} (as before)" >&2
    fi
    case "$mode" in
      restart) [ -n "$sid" ] || break; command claude "${keep[@]}" --resume "$sid" ;;
      handoff) command claude "${keep[@]}" ;;
      *) break ;;
    esac
  done
  return $rc
}
# --- claude-swap integration (end) ---
