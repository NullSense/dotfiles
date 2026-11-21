#!/usr/bin/env bash
# Unit tests for agent-clean's one guard (refusal), `gc`, `register` and the hook's selectors:
# a fake /proc, explicit mtimes and temp git repos; no host process is consulted.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cache="${XDG_CACHE_HOME:-$HOME/.cache}/agent-tmp/agent-clean-tests"
mkdir -p "$cache"
case $(findmnt -n -o FSTYPE -T "$cache") in tmpfs|ramfs) echo 'Disk-backed storage required' >&2; exit 1 ;; esac
scratch=$(mktemp -d "$cache/gc.XXXXXX")
trap 'agent-clean path "$scratch" >/dev/null' EXIT
export TMPDIR="$scratch" AGENT_CLEAN_TEST_ROOT="$ROOT" PYTHONDONTWRITEBYTECODE=1 \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
python3 - <<'PY'
import contextlib, importlib.machinery, importlib.util, io, json, os, shutil, subprocess, sys, time, unittest
from pathlib import Path
from unittest import mock

loader = importlib.machinery.SourceFileLoader('agent_clean', str(Path(os.environ['AGENT_CLEAN_TEST_ROOT']) / 'home/.local/bin/agent-clean'))
spec = importlib.util.spec_from_loader(loader.name, loader)
clean = importlib.util.module_from_spec(spec)
loader.exec_module(clean)
BASE = Path(os.path.realpath(os.environ['TMPDIR']))
NOW = time.time()
OLD = NOW - 7 * 3600  # older than the 6 h guard
FRESH = NOW - 600


def quiet(fn, *args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
        try:
            fn(*args)
        except SystemExit as error:
            return error.code, out.getvalue()
    return 0, out.getvalue()


def age(path, when=OLD):
    for dirpath, dirs, files in os.walk(path):
        for name in dirs + files:
            os.utime(os.path.join(dirpath, name), (when, when), follow_symlinks=False)
    os.utime(path, (when, when), follow_symlinks=False)


def git(*args, cwd):
    subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', *args], cwd=cwd, check=True, capture_output=True)


class Case(unittest.TestCase):
    def setUp(self):
        self.home = Path(os.path.realpath(BASE / self.id().rsplit('.', 1)[-1]))
        self.tmp = self.home / '.cache/agent-tmp'
        self.tmp.mkdir(parents=True)
        self.proc = self.home / 'proc'
        self.proc.mkdir()
        patches = dict(TMP_ROOTS=[self.tmp], REGISTER_ROOT=self.home / '.cache', PROGRAMMING=self.home / 'Programming',
                       WORKTREES=self.home / 'Programming/.sift-worktrees', PROC_ROOT=self.proc, _PROC_INDEX=None,
                       PROCESS_EXCLUDE=self.home / 'exclude.conf', SELECTORS=self.home / 'selectors.conf',
                       HOOK_LOCK=self.home / 'state/hook.lock', LOG=self.home / 'state/agent-clean.log',
                       ENDED_SESSIONS=self.home / 'state/ended.jsonl', containers_mounting=lambda _: [],
                       process_table=lambda: {})
        for name, value in patches.items():
            p = mock.patch.object(clean, name, value)
            p.start()
            self.addCleanup(p.stop)

    def fake_proc(self, pid, cwd=None, exe=None, fds=(), maps=()):
        d = self.proc / str(pid)
        (d / 'fd').mkdir(parents=True)
        if cwd: (d / 'cwd').symlink_to(cwd)
        if exe: (d / 'exe').symlink_to(exe)
        for i, target in enumerate(fds): (d / 'fd' / str(i)).symlink_to(target)
        (d / 'maps').write_text(''.join(f'7f00-7f01 r-xp 00000000 08:01 1 {m}\n' for m in maps))
        clean._PROC_INDEX = None

    def claimed(self, name='lane'):
        root = self.tmp / 'proj' / name
        root.mkdir(parents=True, mode=0o700)
        clean.write_marker(root, {'schema': 1, 'uid': os.getuid(), 'pid': 1, 'pid_start': None, 'comm': 'x',
                                  'session_id': 's', 'agent_id': None, 'created': NOW, 'ended': None})
        return root

    def gc(self, *paths):
        code, out = quiet(clean.main, ['gc', *map(str, paths)])
        self.assertEqual(code, 0, out)
        return out


class InUse(Case):
    def test_busy_by_cwd_exe_mmap_and_fd_and_nothing_else(self):
        root = self.claimed()
        victim = root / 'build'
        (victim / 'bin').mkdir(parents=True)
        (victim / 'bin/tool').write_text('x')
        (root / 'build-other').mkdir()  # a sibling sharing the name prefix
        age(root)
        table = {  # name: fake process using it
            'cwd': dict(cwd=victim / 'bin'),
            'exe': dict(exe=str(victim / 'bin/tool') + ' (deleted)'),
            'mmap': dict(maps=[victim / 'bin/tool']),
            'fd': dict(fds=[victim / 'bin/tool']),
        }
        for pid, (kind, use) in enumerate(table.items(), start=4000):
            with self.subTest(kind):
                self.fake_proc(pid, **use)
                self.assertEqual(clean.users_of(victim), [pid])
                self.assertIn(f'kept    {victim}: in use by pid(s) [{pid}]', self.gc(victim))
                self.assertTrue(victim.exists())
                shutil.rmtree(self.proc / str(pid))
                clean._PROC_INDEX = None
        # Negative control: a process using only the prefix-sharing sibling does not hold it.
        self.fake_proc(4999, cwd=root / 'build-other')
        self.assertEqual(clean.users_of(victim), [])
        self.assertIn(f'removed {victim}', self.gc(victim))
        self.assertFalse(victim.exists())

    def test_an_ancestor_fd_vouches_but_its_cwd_does_not(self):
        target = self.claimed() / 'unit'
        target.mkdir()
        self.fake_proc(10, fds=[target / '.cargo-lock'])
        self.fake_proc(11, cwd=target)
        index = clean.build_proc_index(self.proc, me={10, 11})
        self.assertEqual(sorted({pid for _, pid in index}), [11])


class Recency(Case):
    def test_a_recent_file_keeps_the_tree_and_an_old_one_does_not(self):
        root = self.claimed()
        for name, when in (('recent', FRESH), ('old', OLD)):
            (root / name / 'deep/er').mkdir(parents=True)
            (root / name / 'deep/er/f').write_text('x')
            age(root / name)
            os.utime(root / name / 'deep/er/f', (when, when))
        out = self.gc(root / 'recent', root / 'old')
        self.assertIn(f'kept    {root / "recent"}: written within 6h', out)
        self.assertTrue((root / 'recent').exists() and not (root / 'old').exists(), out)

    def test_a_directory_mtime_alone_is_not_a_write(self):
        root = self.claimed()
        (root / 'pruned/sub').mkdir(parents=True)
        (root / 'pruned/sub/f').write_text('x')
        age(root / 'pruned')
        os.utime(root / 'pruned/sub', (FRESH, FRESH))  # an entry was removed below it just now
        self.assertFalse(clean.newest_write(root / 'pruned', NOW - clean.GC_MIN_AGE))
        os.utime(root / 'pruned/sub/f', (FRESH, FRESH))  # negative control: a file write counts
        self.assertTrue(clean.newest_write(root / 'pruned', NOW - clean.GC_MIN_AGE))

    def test_the_fake_clock_moves_the_guard_and_min_age_never_lowers_it(self):
        root = self.claimed()
        (root / 'f').write_text('x')
        os.utime(root / 'f', (OLD, OLD))
        self.assertIsNone(clean.refusal(root / 'f', gc=True, now=NOW))
        self.assertEqual(clean.refusal(root / 'f', gc=True, now=OLD + 60), 'written within 6h')
        os.utime(root / 'f', (FRESH, FRESH))
        self.assertIn('written within 6h', self.gc('--min-age', '1s', root / 'f'))


class Ownership(Case):
    def test_unclaimed_is_kept_and_claimed_or_registered_goes(self):
        unclaimed = self.tmp / 'proj/stray/data'
        unclaimed.mkdir(parents=True)
        claimed = self.claimed() / 'data'
        claimed.mkdir()
        age(self.tmp)
        out = self.gc(unclaimed, claimed)
        self.assertIn(f'kept    {unclaimed}: unclaimed', out)
        self.assertTrue(unclaimed.exists() and not claimed.exists(), out)

    def test_register_owns_below_the_root_never_the_root_and_sweeps_skip_it(self):
        seeds = self.home / '.cache/sift/target-seeds'
        code, out = quiet(clean.main, ['register', '--project', 'sift', '--kind', 'target-seeds', str(seeds)])
        self.assertEqual((code, out.strip()), (0, str(seeds)))
        (seeds / 'old-key').mkdir()
        age(seeds / 'old-key')
        self.assertIn(f'kept    {seeds}: outside the allowed roots', self.gc(seeds))
        self.assertIn(f'removed {seeds / "old-key"}', self.gc(seeds / 'old-key'))
        # Negative control: the same path without the registration is outside every root.
        (seeds / 'other').mkdir()
        (seeds / clean.MARKER).unlink()
        self.assertIn('outside the allowed roots', self.gc(seeds / 'other'))
        # A registration inside a scratch root survives the stale and session sweeps.
        bench = self.tmp / 'pipeline-owner/bench-stack'
        quiet(clean.main, ['register', '--project', 'sift', '--kind', 'bench', str(bench)])
        marker = clean.read_marker(bench)
        clean.write_marker(bench, {**marker, 'created': 0, 'pid': 999999999})
        with mock.patch.object(clean, 'docker_lines', lambda _: []):
            quiet(clean.main, ['sweep', '--stale'])
        self.assertTrue(bench.exists())
        self.assertEqual(quiet(clean.main, ['register', '--project', 'p', '--kind', 'k', str(self.home / 'elsewhere')])[0], 2)
        self.assertEqual(quiet(clean.main, ['register', '--project', 'p', '--kind', 'k', str(self.claimed('c2'))])[0], 2)


class Exclusion(Case):
    def test_oracle_is_never_touched_by_default_and_the_control_removes_it(self):
        victim = self.claimed('oracle-lane') / 'data'
        victim.mkdir()
        age(victim)
        self.assertIn(f'kept    {victim}: excluded (oracle)', self.gc(victim))  # no file: the default list
        clean.PROCESS_EXCLUDE.write_text('# nothing excluded\n')
        self.assertIn(f'removed {victim}', self.gc(victim))


class Worktrees(Case):
    def setUp(self):
        super().setUp()
        self.repo = self.home / 'Programming/app'
        self.repo.mkdir(parents=True)
        git('init', '-q', '-b', 'main', cwd=self.repo)
        (self.repo / '.gitignore').write_text('target/\n')
        (self.repo / 'a.txt').write_text('a')
        git('add', '.', cwd=self.repo)
        git('commit', '-qm', 'init', cwd=self.repo)
        self.agents = self.repo / '.claude/worktrees'
        self.agents.mkdir(parents=True)

    def worktree(self, name):
        wt = self.agents / name
        git('worktree', 'add', '-q', '-b', name, str(wt), cwd=self.repo)
        (wt / 'target/debug').mkdir(parents=True)
        (wt / 'target/debug/bin').write_text('x')  # ignored build output does not make it dirty
        age(wt)
        age(Path(clean.worktree_gitdir(wt)))
        return wt

    def test_clean_goes_dirty_locked_and_busy_stay(self):
        clean_wt, dirty, untracked, locked, busy = (self.worktree(n) for n in ('agent-clean', 'agent-dirty', 'agent-new', 'agent-locked', 'agent-busy'))
        (dirty / 'a.txt').write_text('edited')
        (untracked / 'new.txt').write_text('new')
        age(dirty); age(untracked)
        (clean_wt / 'core.99').write_bytes(b'core')  # an untracked core dump does not make it dirty
        age(clean_wt)
        git('worktree', 'lock', str(locked), cwd=self.repo)
        self.fake_proc(77, cwd=busy)
        out = self.gc(clean_wt, dirty, untracked, locked, busy)
        for wt, why in ((dirty, 'dirty worktree'), (untracked, 'dirty worktree'), (locked, 'locked worktree'), (busy, 'in use')):
            self.assertIn(f'kept    {wt}: {why}', out)
            self.assertTrue(wt.exists())
        self.assertFalse(clean_wt.exists(), out)
        listed = subprocess.run(['git', 'worktree', 'list'], cwd=self.repo, capture_output=True, text=True).stdout
        self.assertNotIn('worktrees/agent-clean ', listed)  # pruned from the registry
        self.assertEqual(subprocess.run(['git', 'rev-parse', '--verify', '-q', 'agent-clean'], cwd=self.repo).returncode, 0)  # branch stays

    def test_an_unregistered_directory_under_the_worktree_root_is_refused(self):
        fake = self.agents / 'agent-fake'
        fake.mkdir()
        (fake / '.git').write_text(f'gitdir: {self.repo}/.git/worktrees/elsewhere\n')
        age(fake)
        self.assertIn('outside the allowed roots', self.gc(fake))
        self.assertEqual(quiet(clean.main, ['path', str(self.worktree('agent-x'))])[0], 2)  # explicit `path` never takes a worktree

    def test_a_tagged_cargo_target_of_the_main_checkout_is_gc_only(self):
        unit = self.repo / 'target/debug/build/pkg/0123456789abcdef'
        unit.mkdir(parents=True)
        (unit / 'out').write_text('x')
        age(self.repo / 'target')
        self.assertIn(f'kept    {unit}: unclaimed', self.gc(unit))  # untagged: no proof it is Cargo's
        (self.repo / 'target/CACHEDIR.TAG').write_text(clean.CACHEDIR_SIGNATURE + '\n')
        age(self.repo / 'target')
        self.assertIn(f'removed {unit}', self.gc(unit))


    def test_an_untracked_core_dump_goes_and_a_tracked_one_or_other_untracked_file_stays(self):
        (self.repo / 'core.42').write_bytes(b'core')
        (self.repo / 'core.7').write_bytes(b'tracked')
        git('add', 'core.7', cwd=self.repo)
        (self.repo / 'notes.txt').write_text('untracked, not a core')
        for name in ('core.42', 'core.7', 'notes.txt'):
            os.utime(self.repo / name, (OLD, OLD))
        out = self.gc(self.repo / 'core.42', self.repo / 'core.7', self.repo / 'notes.txt')
        self.assertFalse((self.repo / 'core.42').exists(), out)
        self.assertTrue((self.repo / 'core.7').exists() and (self.repo / 'notes.txt').exists(), out)
        self.assertIn(f'kept    {self.repo / "notes.txt"}: unclaimed', out)


class SubagentStopSweep(Case):
    """Regression (2026-11-21): a background subagent ended a turn to wait on its own background
    command; SubagentStop fired, the hook marked its live root ended, and the next stale sweep
    deleted it while the lane was between commands. Claude Code writes `finished: true` to the
    subagent's meta.json during such a wait, so neither the event nor that flag proves a stop."""

    def setUp(self):
        super().setUp()
        p = mock.patch.object(clean, 'CLAUDE_PROJECTS', self.home / '.claude/projects')
        p.start()
        self.addCleanup(p.stop)
        for name, value in (('docker_lines', lambda _: []), ('creator_alive', lambda _: True)):
            p = mock.patch.object(clean, name, value)
            p.start()
            self.addCleanup(p.stop)

    def root(self, name, agent, session='s', written=OLD):
        root = self.tmp / 'proj' / name
        root.mkdir(parents=True, mode=0o700)
        (root / 'work.txt').write_text('lane state')
        clean.write_marker(root, {'schema': 1, 'uid': os.getuid(), 'pid': 1, 'pid_start': None, 'comm': 'x',
                                  'session_id': session, 'agent_id': agent, 'created': written, 'ended': None})
        os.utime(root / 'work.txt', (written, written))
        return root

    def subagent(self, agent, finished, active=OLD, session='s'):
        d = clean.CLAUDE_PROJECTS / '-proj' / session / 'subagents'
        d.mkdir(parents=True, exist_ok=True)
        meta, transcript = d / f'agent-{agent}.meta.json', d / f'agent-{agent}.jsonl'
        meta.write_text(json.dumps({'agentType': 'general-purpose', 'finished': True} if finished else {'agentType': 'x'}))
        transcript.write_text('{}\n')
        for path in (meta, transcript):
            os.utime(path, (active, active))

    def stop(self, agent):
        """The hook's detached half for a SubagentStop, then a later event's stale sweep."""
        quiet(clean.main, ['hook-run', '--session', 's', '--agent', agent, '--cwd', ''])
        return quiet(clean.main, ['sweep', '--stale'])[1]

    def test_subagent_stop_sweeps_only_a_really_stopped_owners_settled_root(self):
        # (case, root owner agent, stopping agent, meta finished, subagent active, root written, survives)
        table = [
            ('owner waiting on a background command', 'a1', 'a1', True, FRESH, FRESH, True),
            ('owner waiting, root idle between commands', 'a1', 'a1', True, FRESH, OLD, True),
            ('owner resumed and running', 'a1', 'a1', False, OLD, OLD, True),
            ("sibling's stop, live owner", 'a1', 'a2', False, FRESH, OLD, True),
            ("sibling's stop, owner record unknown", 'a1', 'a2', None, None, OLD, True),
            ('session root on a subagent stop', None, 'a2', None, None, OLD, True),
            ('owner stopped, root written recently', 'a1', 'a1', True, OLD, FRESH, True),
            ('owner of unknown record stops', 'a1', 'a1', None, None, OLD, True),
            ('owner really stopped, root settled', 'a1', 'a1', True, OLD, OLD, False),
        ]
        for case, owner, stopping, finished, active, written, survives in table:
            with self.subTest(case):
                shutil.rmtree(self.home / '.claude', ignore_errors=True)
                shutil.rmtree(self.tmp / 'proj', ignore_errors=True)
                root = self.root('lane', owner, written=written)
                if finished is not None and owner:
                    self.subagent(owner, finished, active)
                if stopping != owner:
                    self.subagent(stopping, True, OLD)
                out = self.stop(stopping)
                self.assertEqual(root.exists(), survives, out)
                if survives:
                    self.assertIsNone(clean.read_marker(root)['ended'], 'a subagent stop marked a root ended')

    def test_negative_control_the_unguarded_sweep_deletes_the_waiting_lane(self):
        # Without the stop evidence and the recency guard the incident's sequence removes the
        # live root: the table above observes a real deletion path, not a sweep that never runs.
        root = self.root('lane', 'a1', written=OLD)
        self.subagent('a1', True, FRESH)
        with mock.patch.object(clean, 'subagent_running', lambda *a, **k: None), \
                mock.patch.object(clean, 'GC_MIN_AGE', 0):
            out = self.stop('a1')
        self.assertFalse(root.exists(), out)

    def test_session_end_takes_a_settled_session_root_and_keeps_a_recent_one(self):
        settled, recent = self.root('settled', None), self.root('recent', None, written=FRESH)
        quiet(clean.main, ['hook-run', '--session', 's', '--cwd', ''])
        self.assertFalse(settled.exists())
        self.assertTrue(recent.exists() and clean.read_marker(recent)['ended'])


class HookSelectors(Case):
    def test_a_selector_runs_only_for_its_repository(self):
        repo = self.home / 'Programming/sift'
        other = self.home / 'Programming/other'
        for r in (repo, other):
            r.mkdir(parents=True)
            git('init', '-q', cwd=r)
        stamp = self.home / 'ran'
        clean.SELECTORS.write_text(f'# comment\n{repo} sh -c "pwd >> {stamp}" sh\n')
        with mock.patch.object(clean, 'docker_lines', lambda _: []):
            quiet(clean.main, ['hook-run', '--session', 's', '--cwd', str(other)])
            self.assertFalse(stamp.exists())  # negative control: another repository's event
            quiet(clean.main, ['hook-run', '--session', 's', '--cwd', str(repo)])
        self.assertEqual(stamp.read_text().split(), [str(repo)])


if __name__ == '__main__':
    result = unittest.main(argv=['agent-clean-gc'], exit=False, verbosity=1).result
    sys.exit(0 if result.wasSuccessful() else 1)
PY
