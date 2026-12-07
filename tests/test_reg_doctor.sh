#!/bin/bash
# Regressions in doctor.sh:
#   B024 fleet rows keep their fields when one is empty (tab IFS collapsed an empty kit
#        version, so a Mac without overclaude read its dead logins as its version);
#   B034 Claude Code older than 2.1.218 is warned about (keepalive and swaps can log
#        the active account out), compared as versions, not as text.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"
new_home
write_seq 1
ST="$HOME/.claude-swap-backup"
STUB="$HOME/stubbin"; mkdir -p "$STUB"
cat > "$STUB/cswap" <<'EOC'
#!/bin/bash
case "$1" in
  --version) echo "claude-swap 0.26.0" ;;
  list) echo '{"activeAccountNumber":1,"accounts":[{"number":1,"alias":"work","email":"work@example.com","active":true}]}' ;;
esac
EOC
cat > "$STUB/claude" <<'EOC'
#!/bin/bash
[ "$1" = --version ] && echo "${STUB_CC_VER:-2.1.300} (Claude Code)"
exit 0
EOC
chmod +x "$STUB/cswap" "$STUB/claude"
export PATH="$STUB:$PATH" SWAP_GUARD_NO_LAUNCHCTL=1
doc() { bash "$REPO/doctor.sh" 2>&1; }

# B024
echo "1.5.0" > "$ST/kit-version"
echo '{"hosts":["mac a","m2","m3","m4"]}' > "$ST/fleet.json"
jq -n '{macs:[{name:"self", self:true, online:true, kit:"1.5.0"},
  {name:"mac a", online:true, kit:"", dead:["dead@example.com"]},
  {name:"m2", online:true, kit:"1.5.0", dead:[]},
  {name:"m3", online:false},
  {name:"m4", online:true, kit:"", dead:[]}]}' > "$ST/cache/fleet.json"
out="$(doc)"
assert_contains "$out" "m2: online, overclaude 1.5.0" "control: a healthy fleet Mac is ok"
assert_contains "$out" "m3: offline" "control: an offline Mac is flagged"
assert_contains "$out" "m4: overclaude not installed" "control: a Mac without the kit is flagged"
assert_contains "$out" "mac a: overclaude not installed" "B024: an empty kit field next to dead logins still reads as not installed"
assert_absent "$out" "overclaude dead@example.com" "B024: dead logins are never read as a version"
rm -f "$ST/fleet.json"

# B034: warn iff the version sorts below 2.1.218.
for v in 2.1.217:warn 2.1.99:warn 2.0.999:warn 1.9.300:warn 2.1.218:ok 2.1.1000:ok 2.2.0:ok 10.0.0:ok; do
  out="$(STUB_CC_VER="${v%%:*}" doc)"
  if [ "${v#*:}" = warn ]; then
    assert_contains "$out" "Claude Code ${v%%:*} is older than 2.1.218" "B034: Claude Code ${v%%:*} is warned about"
  else
    assert_absent "$out" "is older than 2.1.218" "B034: Claude Code ${v%%:*} is not warned about"
    assert_contains "$out" "Claude Code ${v%%:*}" "control: doctor read Claude Code ${v%%:*}"
  fi
done
rm -rf "$HOME"
finish
