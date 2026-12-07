#!/bin/bash
# Regression B104: remote start runs from the folder's physical path (the folder
# Claude reports and handoff headers carry), also when --dir is reached through a
# symlink. A stub ssh runs the worker side locally; no network.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
STUB="$HOME/stubbin"; mkdir -p "$STUB"
h="$HOME/hosts/w1"; mkdir -p "$h/.local/bin" "$h/real/proj"
ln -s real/proj "$h/link"
cat > "$h/.local/bin/claude" <<'EOC'
#!/bin/bash
case "$1" in agents) echo '[]'; exit 0;; esac
printf '%s\n' "$PWD" > "$HOME/cwd"; pwd -P > "$HOME/cwd-physical"
echo "Started in the background: 1a2b3c4d"
EOC
chmod +x "$h/.local/bin/claude"
cat > "$STUB/ssh" <<'EOC'
#!/bin/bash
while [ $# -gt 0 ] && [ "$1" != "--" ]; do shift; done; shift
h="$1"; shift
[ -d "$HOME/hosts/$h" ] || exit 255
[ "$*" = "bash -s" ] || cat > /dev/null
cd "$HOME/hosts/$h" && HOME="$HOME/hosts/$h" PATH="/usr/bin:/bin:/usr/sbin:/sbin" bash -c "$*"
EOC
chmod +x "$STUB/ssh"
export PATH="$STUB:$PATH"
P="$(cd "$h/real/proj" && pwd -P)"
out="$("$SG" remote start w1 --dir real/proj fix it)"
assert_eq "$(printf '%s' "$out" | jq -r .started)" "true" "control: remote start works"
assert_eq "$(cat "$h/cwd")" "$P" "B104: a plain folder under a symlinked home runs at its physical path"
rm -f "$h/cwd"
out="$("$SG" remote start w1 --dir link fix it)"
assert_eq "$(printf '%s' "$out" | jq -r .started)" "true" "control: a symlinked folder starts too"
assert_eq "$(cat "$h/cwd" 2>/dev/null)" "$P" "B104: a folder reached through a symlink runs at its physical path"
assert_eq "$(cat "$h/cwd" 2>/dev/null)" "$(cat "$h/cwd-physical" 2>/dev/null)" "B104: the start folder is what pwd -P says there"
d="$(printf '%s' "$out" | jq -r '.dir // empty')"
[ -z "$d" ] || assert_eq "$d" "$P" "B104: and the folder reported back is the physical one"
rm -rf "$HOME"
finish
