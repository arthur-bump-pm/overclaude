#!/bin/bash
# Regression D9: an unfinished install journal stays recoverable after an upgrade.
#  - one left by an older kit (it names one managed file fewer) is rolled back by
#    `recover`, and the next install goes ahead;
#  - after the home folder's real path changes, list/apply/recover still work, and
#    recovery writes only where the managed files now are;
#  - a journal whose home or targets point somewhere else never writes there.
. "$(dirname "$0")/lib.sh"
new_home
python3 - "$REPO" "$HOME" <<'PY'
import contextlib, importlib.machinery, importlib.util, io, json, os, pathlib, shutil, sys
from unittest import mock
repo, root = map(pathlib.Path, sys.argv[1:]); script = repo / 'bin/overclaude-install-transaction'
loader = importlib.machinery.SourceFileLoader('txn', str(script)); spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec); loader.exec_module(mod)
fails = []
def check(ok, what):
    print(('  ok   ' if ok else '  FAIL [test_reg_install_recover.sh] ') + what)
    if not ok: fails.append(what)

def newhome(label):
    home = root / label; home.mkdir(); (home/'.claude').mkdir(); (home/'.claude/settings.json').write_text('{"model":"mine"}\n'); return home

def invoke(home, args):
    env = mock.patch.dict(os.environ, {'HOME': str(home)})
    argv = mock.patch.object(sys, 'argv', ['txn', '--payload', str(repo)] + args)
    with env, argv, contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        return mod.main()

def journal_of(home):
    d = home/'.claude-swap-backup/install-transactions'
    j = next(p for p in d.iterdir() if p.is_dir()); return j, json.loads((j/'journal.json').read_text())

# 1. An install by an older kit (one managed file fewer) stopped half way.
home = newhome('older-kit')
check(invoke(home, ['apply', '--version', 'test']) == 0, 'control: a first install works')
j, m = journal_of(home)
dropped = next(e for e in m['entries'] if e['rel'].startswith('.local/bin/'))
m['entries'] = [e for e in m['entries'] if e is not dropped]; m['state'] = 'applying'
(j/'journal.json').write_text(json.dumps(m))
check(invoke(home, ['list']) == 0, "an older kit's unfinished journal lists")
check(invoke(home, ['apply', '--version', 'test']) != 0, 'and still blocks a new install until it is recovered')
check(invoke(home, ['recover', '--transaction', j.name]) == 0, 'recover rolls it back')
check(json.loads((home/'.claude/settings.json').read_text()) == {'model': 'mine'}, 'settings are back as they were')
check(json.loads((j/'journal.json').read_text())['state'] == 'rolled_back', 'the journal is rolled back')
check(invoke(home, ['apply', '--version', 'test']) == 0, 'then the new install goes ahead')

# 2. The home folder's real path changed (moved; the old path is now a link to it).
for state in ('committed', 'applying'):
    old = newhome('moved-' + state)
    check(invoke(old, ['apply', '--version', 'test']) == 0, 'control: install before the move (' + state + ')')
    j, m = journal_of(old); m['state'] = state; (j/'journal.json').write_text(json.dumps(m))
    new = root / ('moved-' + state + '-new'); old.rename(new); old.symlink_to(new)
    check(invoke(old, ['list']) == 0, 'list works after the move (' + state + ')')
    if state == 'applying':
        check(invoke(old, ['recover', '--transaction', j.name]) == 0, 'recover works after the move')
        check(json.loads((new/'.claude/settings.json').read_text()) == {'model': 'mine'}, 'and puts settings back in the moved home')
    check(invoke(old, ['apply', '--version', 'test']) == 0, 'apply works after the move (' + state + ')')
# The old path gone altogether (the journal names a home that no longer exists).
gone = newhome('gone-old')
check(invoke(gone, ['apply', '--version', 'test']) == 0, 'control: install before the rename')
here = root / 'gone-new'; gone.rename(here)
check(invoke(here, ['list']) == 0, 'list works when the old home path no longer exists')
check(invoke(here, ['apply', '--version', 'test']) == 0, 'and so does apply')

# 3. A forged journal never writes outside where the managed files are.
home = newhome('forged'); victim = root / 'victim'; (victim/'.claude').mkdir(parents=True)
(victim/'.claude/settings.json').write_text('VICTIM\n')
check(invoke(home, ['apply', '--version', 'test']) == 0, 'control: install for the forged case')
j, good = journal_of(home)
for label, change in (('home', lambda m: m.update(home=str(victim))),
                      ('targets', lambda m: [e[f].update(target=e[f]['target'].replace(str(home), str(victim))) for e in m['entries'] for f in ('before', 'after')])):
    m = json.loads(json.dumps(good)); m['state'] = 'applying'; change(m)
    (j/'journal.json').write_text(json.dumps(m))
    invoke(home, ['recover', '--transaction', j.name])
    check((victim/'.claude/settings.json').read_text() == 'VICTIM\n', 'a journal with a forged ' + label + ' leaves the other folder alone')
    check(not (victim/'.local').exists(), 'and creates nothing there (' + label + ')')
sys.exit(1 if fails else 0)
PY
rc=$?
rm -rf "$HOME"
[ "$rc" -eq 0 ] && echo "test_reg_install_recover.sh: passed" || echo "test_reg_install_recover.sh: FAILED"
[ "$rc" -eq 0 ] || exit 1
