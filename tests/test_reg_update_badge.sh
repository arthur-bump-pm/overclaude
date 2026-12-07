#!/bin/bash
# Regression B016: the statusline's update badge names the upgrade that fits how the
# kit was installed: `overclaude update` when the overclaude CLI exists (pipx/uv/pip),
# `git pull && ./install.sh` for a git-checkout install (no CLI).
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SL="$REPO/statusline/statusline-command.sh"
new_home
ST="$HOME/.claude-swap-backup"
echo "1.2.0" > "$ST/kit-version"
jq -cn --argjson t "$(date +%s)" '{version:"1.3.0", checkedAt:$t}' > "$ST/cache/latest-version.json"
# A PATH without any overclaude CLI (this Mac may have one): only the tools needed.
MIN="$HOME/minbin"; mkdir -p "$MIN"
for t in jq git python3 perl; do p="$(command -v "$t" 2>/dev/null)" && ln -s "$p" "$MIN/$t"; done
CLI="$HOME/clibin"; mkdir -p "$CLI"; printf '#!/bin/bash\nexit 0\n' > "$CLI/overclaude"; chmod +x "$CLI/overclaude"
render() { echo '{"model":{"display_name":"m"},"workspace":{"current_dir":"/x"},"context_window":{"used_percentage":1}}' \
  | PATH="$1:$HOME/.stub-security:/usr/bin:/bin:/usr/sbin:/sbin" bash "$SL" 2>/dev/null | strip_ansi; }
out="$(render "$MIN")"
assert_contains "$out" "overclaude 1.3.0 available" "control: the badge shows when outdated"
assert_contains "$out" "git pull && ./install.sh" "B016: a git-checkout install (no overclaude CLI) is told git pull && ./install.sh"
assert_absent "$out" "overclaude update" "B016: and never a CLI it does not have"
out="$(render "$CLI:$MIN")"
assert_contains "$out" "overclaude update" "with the CLI installed: overclaude update"
assert_absent "$out" "git pull" "and no git instructions"
rm -rf "$HOME"
finish
