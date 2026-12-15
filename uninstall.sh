#!/bin/bash
# uninstall.sh — overclaude uninstaller.
# macOS /bin/bash 3.2 compatible. set -u; errors handled explicitly.
# Removes what install.sh added. Does NOT touch ~/.claude-swap-backup (user state).

set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
FRAG="$SCRIPT_DIR/settings/settings-fragment.json"
[ -f "$FRAG" ] || FRAG=/dev/null
CLAUDE_DIR="$HOME/.claude"
LOCALBIN="$HOME/.local/bin"
SETTINGS="$CLAUDE_DIR/settings.json"
CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
ZSHRC="$HOME/.zshrc"

BEGIN_MARKER='# --- claude-swap integration (begin) ---'
END_MARKER='# --- claude-swap integration (end) ---'

EPOCH=$(date +%s)

DID=()
SKIPPED=()
WARNED=()
note_did()  { DID[${#DID[@]}]="$1"; echo "  [-] $1"; }
note_skip() { SKIPPED[${#SKIPPED[@]}]="$1"; echo "  [=] $1"; }
note_warn() { WARNED[${#WARNED[@]}]="$1"; echo "  [!] $1" >&2; }
die()       { echo "uninstall: ERROR: $1" >&2; exit 1; }

backup_file() {
  bf_path="$1"
  if [ -f "$bf_path" ]; then
    cp -p "$bf_path" "$bf_path.bak-$EPOCH" || die "backup failed: $bf_path"
    echo "$bf_path.bak-$EPOCH"
  fi
}

echo "== overclaude uninstaller =="
echo "   epoch: $EPOCH"
echo

# ---------------------------------------------------------------------------
# 0. LaunchAgents (auto-swap, keepalive, memwatch; must go before swap-guard is removed).
# ---------------------------------------------------------------------------
AUTO_PLIST="$HOME/Library/LaunchAgents/com.overclaude.autoswap.plist"
# SWAP_GUARD_NO_LAUNCHCTL (tests): a throwaway $HOME must never touch the real
# user's launchd domain, which is keyed by uid, not by $HOME.
LCTL=launchctl; [ -n "${SWAP_GUARD_NO_LAUNCHCTL:-}" ] && LCTL=false
if [ -f "$AUTO_PLIST" ] || $LCTL print "gui/$(id -u)/com.overclaude.autoswap" >/dev/null 2>&1; then
  echo "-- auto-swap agent --"
  $LCTL bootout "gui/$(id -u)/com.overclaude.autoswap" >/dev/null 2>&1
  rm -f "$AUTO_PLIST" && note_did "removed auto-swap LaunchAgent" || note_warn "could not remove $AUTO_PLIST"
fi

KA_PLIST="$HOME/Library/LaunchAgents/com.overclaude.keepalive.plist"
if [ -f "$KA_PLIST" ] || $LCTL print "gui/$(id -u)/com.overclaude.keepalive" >/dev/null 2>&1; then
  echo "-- keepalive agent --"
  $LCTL bootout "gui/$(id -u)/com.overclaude.keepalive" >/dev/null 2>&1
  rm -f "$KA_PLIST" && note_did "removed keepalive LaunchAgent" || note_warn "could not remove $KA_PLIST"
fi

MW_PLIST="$HOME/Library/LaunchAgents/com.overclaude.memwatch.plist"
if [ -f "$MW_PLIST" ] || $LCTL print "gui/$(id -u)/com.overclaude.memwatch" >/dev/null 2>&1; then
  echo "-- memory watcher --"
  $LCTL bootout "gui/$(id -u)/com.overclaude.memwatch" >/dev/null 2>&1
  rm -f "$MW_PLIST" && note_did "removed memory watcher LaunchAgent" || note_warn "could not remove $MW_PLIST"
fi

TA_PLIST="$HOME/Library/LaunchAgents/com.overclaude.take.plist"
if [ -f "$TA_PLIST" ] || $LCTL print "gui/$(id -u)/com.overclaude.take" >/dev/null 2>&1; then
  echo "-- take agent --"
  $LCTL bootout "gui/$(id -u)/com.overclaude.take" >/dev/null 2>&1
  rm -f "$TA_PLIST" && note_did "removed take agent LaunchAgent" || note_warn "could not remove $TA_PLIST"
fi

LA_PLIST="$HOME/Library/LaunchAgents/com.overclaude.login.plist"
if [ -f "$LA_PLIST" ] || $LCTL print "gui/$(id -u)/com.overclaude.login" >/dev/null 2>&1; then
  echo "-- login agent --"
  $LCTL bootout "gui/$(id -u)/com.overclaude.login" >/dev/null 2>&1
  rm -f "$LA_PLIST" && note_did "removed login agent LaunchAgent" || note_warn "could not remove $LA_PLIST"
fi

# ---------------------------------------------------------------------------
# 1. Remove copied files.
# ---------------------------------------------------------------------------
echo "-- files --"
for p in \
  "$LOCALBIN/swap-guard" \
  "$LOCALBIN/overclaude-checkpoint" \
  "$LOCALBIN/overclaude-codex-continue" \
  "$LOCALBIN/overclaude-codex-probe" \
  "$LOCALBIN/overclaude-grok-usage" \
  "$LOCALBIN/overclaude-codex-pool" \
  "$CLAUDE_DIR/skills/swap/SKILL.md" \
  "$CLAUDE_DIR/skills/handoff/SKILL.md" \
  "$CLAUDE_DIR/skills/checkpoint/SKILL.md" \
  "$CLAUDE_DIR/hooks/handoff-inject.sh" \
  "$CLAUDE_DIR/hooks/ctx-watch.sh" \
  "$CLAUDE_DIR/hooks/ctx-notify.sh" \
  "$CLAUDE_DIR/statusline-command.sh" \
  "$CLAUDE_DIR/ULTRACODE.md" ; do
  if [ -f "$p" ]; then
    rm -f "$p" && note_did "removed $p" || note_warn "could not remove $p"
  else
    note_skip "not present: $p"
  fi
done

# Prune now-empty skill directories (never touch anything non-empty).
for runtime_file in README.md __init__.py tomli/LICENSE tomli/__init__.py tomli/_parser.py tomli/_re.py tomli/_types.py tomli/py.typed; do
  p="$LOCALBIN/overclaude_runtime/$runtime_file"
  if [ -f "$p" ]; then
    rm -f "$p" && note_did "removed $p" || note_warn "could not remove $p"
  fi
done
# Bytecode and user files are left alone; remove only empty runtime directories.
rmdir "$LOCALBIN/overclaude_runtime/tomli" "$LOCALBIN/overclaude_runtime" 2>/dev/null || true
for d in "$CLAUDE_DIR/skills/swap" "$CLAUDE_DIR/skills/handoff" "$CLAUDE_DIR/skills/checkpoint"; do
  [ -d "$d" ] && rmdir "$d" 2>/dev/null && note_did "removed empty dir $d"
done
echo

# ---------------------------------------------------------------------------
# 2. CLAUDE.md — remove the @ULTRACODE.md import line older versions added.
# ---------------------------------------------------------------------------
echo "-- CLAUDE.md --"
# Same rule as install.sh: a line that is @ULTRACODE.md once surrounding whitespace
# (spaces, tabs, a CRLF's \r) is stripped.
if [ -f "$CLAUDE_MD" ] && LC_ALL=C grep -qE $'^[ \t\r\v\f]*@ULTRACODE\\.md[ \t\r\v\f]*$' "$CLAUDE_MD"; then
  b=$(backup_file "$CLAUDE_MD")
  # Delete only those lines; every other line is kept byte for byte.
  LC_ALL=C awk '{ l = $0; gsub(/^[ \t\r\v\f]+|[ \t\r\v\f]+$/, "", l) } l != "@ULTRACODE.md"' "$CLAUDE_MD" >"$CLAUDE_MD.tmp-$EPOCH" \
    && cat "$CLAUDE_MD.tmp-$EPOCH" >"$CLAUDE_MD" && rm -f "$CLAUDE_MD.tmp-$EPOCH" \
    && note_did "removed @ULTRACODE.md line from $CLAUDE_MD (backup: $b)" \
    || note_warn "could not edit $CLAUDE_MD"
else
  note_skip "no @ULTRACODE.md line in CLAUDE.md"
fi
echo

# ---------------------------------------------------------------------------
# 3. .zshrc — delete the block between the begin/end markers (inclusive).
# ---------------------------------------------------------------------------
echo "-- .zshrc --"
# Refuse unless exactly one begin line and one end line exist, in that order: a
# missing or edited end marker would otherwise drop everything below the block.
zshrc_markers_ok() {
  awk -v b="$BEGIN_MARKER" -v e="$END_MARKER" '
    { sub(/\r$/, "") }
    $0 == b { nb++; if (ne > 0) bad = 1 }
    $0 == e { ne++; if (nb == 0) bad = 1 }
    END { exit !(nb == 1 && ne == 1 && !bad) }' "$ZSHRC"
}
if [ -f "$ZSHRC" ] && grep -qF "$BEGIN_MARKER" "$ZSHRC" && ! zshrc_markers_ok; then
  note_warn "claude-swap block in $ZSHRC has a missing, edited or duplicated marker line — left untouched; remove it by hand"
elif [ -f "$ZSHRC" ] && grep -qF "$BEGIN_MARKER" "$ZSHRC"; then
  b=$(backup_file "$ZSHRC")
  # Buffers runs of blank lines so the single separator blank that install.sh
  # adds before the block is consumed with it (keeps install/uninstall cycles
  # byte-idempotent); at most one blank is dropped, user blank lines survive.
  awk -v b="$BEGIN_MARKER" -v e="$END_MARKER" '
    { line = $0; sub(/\r$/, "", line) }
    line == b { drop = 1
              if (pending > 0) pending--
              while (pending > 0) { print ""; pending-- } }
    drop != 1 {
      if ($0 == "") { pending++ }
      else { while (pending > 0) { print ""; pending-- }; print }
    }
    line == e { drop = 0 }
    END { while (pending > 0) { print ""; pending-- } }
  ' "$ZSHRC" >"$ZSHRC.tmp-$EPOCH" \
    && cat "$ZSHRC.tmp-$EPOCH" >"$ZSHRC" && rm -f "$ZSHRC.tmp-$EPOCH" \
    && note_did "removed claude-swap block from $ZSHRC (backup: $b)" \
    || note_warn "could not edit $ZSHRC"
  note_warn "Open a new shell for the change to take effect."
else
  note_skip "no claude-swap block in .zshrc"
fi
echo

# ---------------------------------------------------------------------------
# 4. settings.json — remove ONLY our entries (jq, exact command matches).
# ---------------------------------------------------------------------------
echo "-- settings.json --"
if [ ! -f "$SETTINGS" ]; then
  note_skip "no settings.json"
elif ! jq empty "$SETTINGS" >/dev/null 2>&1; then
  note_warn "$SETTINGS is not valid JSON; leaving it untouched."
else
  # Every hook command the kit's fragment registers is removed (exact match),
  # plus the commands of older kit versions; emptied structures are pruned.
  CLEANED=$(jq --slurpfile frag "$FRAG" '
    ([$frag[0].hooks[]?[]?.hooks[]?.command]
     + ["bash ~/.claude/hooks/handoff-inject.sh", "bash ~/.claude/hooks/ctx-watch.sh",
        "bash ~/.claude/hooks/ctx-notify.sh", "~/.local/bin/swap-guard budget --hook",
        "~/.local/bin/swap-guard ratelimit", "~/.local/bin/swap-guard artifact-log",
        "~/.local/bin/swap-guard route-guard"]) as $ours
    | (if (.permissions.allow) != null then
         .permissions.allow |= map(select(. != "Bash(cswap *)" and . != "Bash(swap-guard *)" and . != "Bash(overclaude-codex-continue *)" and . != "Bash(overclaude-checkpoint *)"))
       else . end)
    | (if (.hooks | type) == "object" then
         .hooks |= with_entries(.value |= (if type == "array"
           then map(select((any(.hooks[]?; (.command // "") as $c | $ours | index($c))) | not))
           else . end))
         | .hooks |= with_entries(select(.value != []))
       else . end)
    | (if (.statusLine.command // "") == "bash ~/.claude/statusline-command.sh"
         then del(.statusLine) else . end)
    # Prune structures that we emptied (never delete non-empty user content).
    | (if (.permissions.allow?) == [] then del(.permissions.allow) else . end)
    | (if (.permissions?) == {} then del(.permissions) else . end)
    | (if (.hooks?) == {} then del(.hooks) else . end)
  ' "$SETTINGS") || die "jq cleanup failed for settings.json"

  CUR_NORM=$(jq -S . "$SETTINGS" 2>/dev/null)
  NEW_NORM=$(printf '%s' "$CLEANED" | jq -S . 2>/dev/null)
  if [ "$CUR_NORM" = "$NEW_NORM" ]; then
    note_skip "settings.json has no kit entries (no change)"
  else
    b=$(backup_file "$SETTINGS")
    printf '%s\n' "$CLEANED" | jq . >"$SETTINGS.tmp-$EPOCH" || die "could not render settings.json"
    mv "$SETTINGS.tmp-$EPOCH" "$SETTINGS" || die "could not write $SETTINGS"
    note_did "removed kit entries from settings.json (backup: $b)"
  fi
fi
echo

# ---------------------------------------------------------------------------
# Summary + state note.
# ---------------------------------------------------------------------------
echo "== summary =="
echo "  changed:  ${#DID[@]}"
echo "  skipped:  ${#SKIPPED[@]}"
echo "  warnings: ${#WARNED[@]}"
echo
echo "NOTE: runtime state under ~/.claude-swap-backup/ was left in place (user data)."
echo "      It also holds cswap's account list (slots and names; the logins are in the keychain)."
echo "      To remove it as well, run:  rm -rf ~/.claude-swap-backup   (cswap then forgets every account)"
echo "      One-year tokens from 'swap-guard token add' stay in the keychain (service overclaude-token);"
echo "      revoke them on claude.ai and remove them with:  security delete-generic-password -s overclaude-token -a <label>"
echo "      Timestamped .bak-$EPOCH backups of edited files were kept alongside them."
# The menu bar app polls swap-guard, which is gone now.
for app in "/Applications/Huddle.app" "$HOME/Applications/Huddle.app"; do
  if [ -d "$app" ]; then
    echo "      Huddle (the menu bar app) is still installed at $app: quit it, remove it from"
    echo "      System Settings > General > Login Items, then move it to the Trash."
  fi
done
echo "      Last step, the packages themselves:  pipx uninstall overclaude   and   pipx uninstall claude-swap"
echo "      (installed with uv instead? uv tool uninstall overclaude   and   uv tool uninstall claude-swap)"
echo "Done."
