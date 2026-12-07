#!/bin/bash
# Regressions in swap-guard token add (stub claude + security; the API is made
# unreachable with a dead local proxy, so nothing leaves this Mac):
#   B038 offline, a token that could not be checked is "could-not-verify", never
#        "token-did-not-work" (jq's // took false for missing);
#   B033 SWAP_TOKEN_TEST_VALID (a test hook) changes nothing unless SWAP_TOKEN_TEST
#        is set too;
#   B032 the sign-in URL line goes through the token mask.
. "$(dirname "$0")/lib.sh"
REPO="${OC_REPO:-$REPO}"; SG="$REPO/bin/swap-guard"
new_home
write_seq 1
command -v python3 >/dev/null 2>&1 || { echo "test_reg_token.sh: SKIPPED (no python3)"; exit 0; }

STUB="$HOME/stubbin"; mkdir -p "$STUB"
TOK="sk-ant-oat01-$(printf 'Qm7_-%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20)xyz"
cat > "$STUB/claude" <<EOF
#!/bin/bash
[ "\$1" = setup-token ] || exit 9
echo "Browser didn't open? Use the url below to sign in:"
echo "https://claude.ai/oauth/authorize?code=true&state=\${STUB_STATE:-abc123}"
perl -e 'select(undef,undef,undef,0.2)'
echo "Your OAuth token (valid for 1 year): $TOK"
echo "Store this token securely."
EOF
cat > "$STUB/security" <<'EOF'
#!/bin/bash
all="$*"
a=""; s=""; while [ $# -gt 0 ]; do case "$1" in -a) a="$2"; shift;; -s) s="$2"; shift;; esac; shift; done
f="$HOME/keychain-$s-$a"
case "$all" in
  *add-generic-password*)  IFS= read -r p1; IFS= read -r p2; [ "$p1" = "$p2" ] || exit 1; printf '%s' "$p1" > "$f";;
  *find-generic-password*) [ -f "$f" ] && cat "$f" || exit 44;;
  *delete-generic-password*) rm -f "$f";;
esac
EOF
chmod +x "$STUB/claude" "$STUB/security"
# Every HTTPS request goes to a closed local port: "the API could not be reached".
export PATH="$STUB:$PATH" SWAP_TOKEN_NO_PROBE=1 https_proxy=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 no_proxy= NO_PROXY=
unset SWAP_TOKEN_TEST SWAP_TOKEN_TEST_VALID
KC="$HOME/keychain-overclaude-token-work@example.com"
saved() { [ -f "$KC" ] && echo saved || echo none; }

# Control (every version): with both test variables the hook vouches, and it saves.
out="$(SWAP_TOKEN_TEST=1 SWAP_TOKEN_TEST_VALID="$TOK" "$SG" token add work < /dev/null 2>&1)"
assert_contains "$out" '"saved":true' "control: with both test variables set the token is saved"
assert_eq "$(saved)" "saved" "control: in the keychain"
"$SG" token rm work >/dev/null 2>&1; rm -f "$KC"

# B038: the test switch on but no verdict given → the real check, which can't connect.
out="$(SWAP_TOKEN_TEST=1 "$SG" token add work < /dev/null 2>&1)"
assert_contains "$out" '"error":"could-not-verify"' "B038: offline → could-not-verify"
assert_absent "$out" 'token-did-not-work' "B038: offline is never called a rejected token"
assert_eq "$(saved)" "none" "B038: and nothing is saved"

# B033: without SWAP_TOKEN_TEST, SWAP_TOKEN_TEST_VALID must not vouch for the token.
# token add wants a terminal when the test switch is off: give it a pty.
# (Not pty.spawn: on Python 3.9 it spins forever once stdin is at EOF.) Hard 60 s cap.
ONPTY='import os, pty, signal, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
signal.signal(signal.SIGALRM, lambda *a: os.kill(pid, signal.SIGKILL))
signal.alarm(60)
while True:
    try:
        d = os.read(fd, 65536)
    except OSError:
        break
    if not d:
        break
    os.write(1, d)
_, st = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(st) & 255)'
out="$(SWAP_TOKEN_TEST_VALID="$TOK" python3 -c "$ONPTY" "$SG" token add work < /dev/null 2>&1 | tr -d '\r')"
assert_contains "$out" "Creating a one-year token" "B033 control: token add ran on the pty"
assert_eq "$(saved)" "none" "B033: SWAP_TOKEN_TEST_VALID alone does not get an unchecked token saved"
assert_absent "$out" '"saved":true' "B033: and it is not reported saved"
"$SG" token rm work >/dev/null 2>&1; rm -f "$KC"

# B032: a token-shaped piece inside the sign-in URL is masked on the URL line.
out="$(STUB_STATE='sk-ant-oat01-Zq4Wv9' SWAP_TOKEN_TEST=1 SWAP_TOKEN_TEST_VALID="$TOK" "$SG" token add work < /dev/null 2>&1)"
assert_contains "$out" "https://claude.ai/oauth/authorize?code=true&state=" "B032 control: the sign-in URL is shown"
assert_absent "$out" "Zq4Wv9" "B032: the token-like part of the URL is not shown"
assert_absent "$out" "sk-ant-" "B032: not even its prefix"
assert_absent "$out" "Qm7_" "no part of the real token is shown"

rm -rf "$HOME"
finish
