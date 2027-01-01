#!/usr/bin/env python3
"""Forge sync and cell locking: Git for people who do not use the terminal.

    forge sync status|pull|share|discard|resolve|log
    forge cell list|edit|done|release
    gitsync.py hook pre-push|post-checkout|post-merge   (from forge/share/git-hooks)

The contract (arguments, JSON keys, exit codes) is docs/dev/interfaces.md,
sections "Sync" and "Cell locking". Cells are the unit: every file under
analog/libs/<lib>/<cell>/ belongs to the cell <lib>/<cell>.

Rules this file keeps:
  - Messages go to stderr, are short and say what to do next; --json output
    is the only thing on stdout. Exit 0 ok, 1 error, 2 usage, 3 refused.
  - Git is never left in the middle of a merge or rebase by forge. When two
    people changed the same cell, the pull is undone and the user picks a
    whole cell with "forge sync resolve LIB/CELL --mine|--theirs"; the next
    pull applies the saved choices.
  - Files of a cell that is open in Virtuoso (a live .cdslck of this user)
    are never rewritten: commands that would touch them refuse (exit 3).

Lock back ends (FORGE_LOCK_BACKEND):
  claims (default) one file per claimed cell, analog/claims/<lib>/<cell>,
                   committed and pushed to the shared branch; the first push
                   wins because the second is not a fast-forward.
  lfs              Git LFS locks on the same paths (UNTESTED: needs git-lfs
                   and a GitHub remote).

Runs on the system python3 of Rocky Linux 8 (3.6): no dataclasses, no
walrus, subprocess.run without text=/capture_output=.
"""
import argparse
import datetime
import getpass
import json
import os
import re
import socket
import subprocess
import sys
import time

LIBS = 'analog/libs'
CLAIMS = 'analog/claims'
ZERO = '0' * 40
HOOK_MARK = 'Forge stopped this push:'

GIT_ENV = dict(os.environ)
GIT_ENV.update(LC_ALL='C', LANGUAGE='C', GIT_TERMINAL_PROMPT='0')


class Stop(Exception):
    """End the command with a plain-language message and an exit code."""

    def __init__(self, msg, code=1):
        Exception.__init__(self, msg)
        self.msg = msg
        self.code = code


def refuse(msg):
    return Stop(msg, 3)


def say(msg):
    sys.stderr.buffer.write((msg.rstrip('\n') + '\n').encode('utf-8', 'replace'))
    sys.stderr.flush()


def emit_json(obj):
    sys.stdout.buffer.write((json.dumps(obj, ensure_ascii=False) + '\n').encode('utf-8'))
    sys.stdout.flush()


def out(text):
    sys.stdout.buffer.write((text + '\n').encode('utf-8', 'replace'))


def join_names(names):
    names = list(names)
    return ', '.join(names) if names else '(none)'


# --------------------------------------------------------------------- git

class Res(object):
    def __init__(self, rc, out, err):
        self.rc, self.out, self.err = rc, out, err


def git_detail(r):
    lines = [l.strip() for l in (r.err + '\n' + r.out).splitlines() if l.strip()]
    lines = [l for l in lines if not l.startswith('hint:')]
    return lines[-1] if lines else 'exit code %d' % r.rc


def run_git(root, args, check=True, env=None, inp=None):
    cmd = ['git', '-C', root, '-c', 'core.quotePath=false'] + list(args)
    e = GIT_ENV if env is None else dict(GIT_ENV, **env)
    try:
        if inp is None:
            p = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, env=e)
        else:
            p = subprocess.run(cmd, input=inp.encode('utf-8'), stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, env=e)
    except OSError:
        raise Stop('Git is not installed on this computer.')
    r = Res(p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace'))
    if check and r.rc != 0:
        raise Stop('Git could not run "git %s": %s' % (args[0], git_detail(r)))
    return r


def conf_value(root, key):
    """KEY=value from forge.conf, without running it (hooks have no forge env)."""
    try:
        with open(os.path.join(root, 'forge.conf'), encoding='utf-8') as f:
            for line in f:
                m = re.match(r'\s*(?:export\s+)?%s=(.*)$' % key, line)
                if m:
                    return m.group(1).split('#')[0].strip().strip('"\'')
    except OSError:
        pass
    return ''


class Ctx(object):
    def __init__(self, root):
        self.root = root
        self.user = os.environ.get('USER') or getpass.getuser()
        self.host = socket.gethostname().split('.')[0]
        self.backend = (os.environ.get('FORGE_LOCK_BACKEND') or
                        conf_value(root, 'FORGE_LOCK_BACKEND') or 'claims')
        self.keep_remote = os.environ.get('FORGE_KEEP_REMOTE_LOCKS', '0') == '1'

    def git(self, *args, **kw):
        return run_git(self.root, args, **kw)

    def git_path(self, name):
        p = self.git('rev-parse', '--git-path', name).out.strip()
        return p if os.path.isabs(p) else os.path.join(self.root, p)

    def config(self, key):
        return self.git('config', '--get', key, check=False).out.strip()

    def state_dir(self):
        d = self.git_path('forge')
        if not os.path.isdir(d):
            os.makedirs(d)
        return d


def find_root(path):
    if not path or not os.path.isdir(path):
        raise Stop('No project checkout selected. Pick a project in the Design Hub, '
                   'or run this inside your project folder.')
    r = run_git(path, ['rev-parse', '--show-toplevel'], check=False)
    if r.rc != 0:
        raise Stop('%s is not a Git checkout, so there is nothing to sync.' % path)
    return r.out.strip()


def check_backend(ctx):
    if ctx.backend not in ('claims', 'lfs'):
        raise Stop('FORGE_LOCK_BACKEND must be "claims" or "lfs", not "%s". '
                   'Fix it in forge.conf or your config.sh.' % ctx.backend)
    if ctx.backend == 'lfs' and ctx.git('lfs', 'version', check=False).rc != 0:
        raise Stop('This project uses Git LFS locks (FORGE_LOCK_BACKEND=lfs), but git-lfs '
                   'is not installed for you. Run "forge install", then try again.')


# ------------------------------------------------------------ cells, units

def unit_of(path):
    """('cell', lib, cell) for anything under analog/libs/<lib>/<cell>/, else ('file', path, None)."""
    p = path.split('/')
    if len(p) >= 5 and p[0] == 'analog' and p[1] == 'libs' and p[2] and p[3]:
        return ('cell', p[2], p[3])
    return ('file', path, None)


def dir_unit(path):
    """Like unit_of, but analog/libs/<lib>/<cell> itself (a folder) is the cell."""
    p = path.split('/')
    if len(p) == 4 and p[0] == 'analog' and p[1] == 'libs':
        return ('cell', p[2], p[3])
    return unit_of(path)


def unit_path(u):
    return '%s/%s/%s' % (LIBS, u[1], u[2]) if u[0] == 'cell' else u[1]


def unit_name(u):
    return '%s/%s' % (u[1], u[2]) if u[0] == 'cell' else u[1]


def upath_name(up):
    return unit_name(dir_unit(up))


def cell_key(lib, cell):
    return '%s/%s/%s' % (LIBS, lib, cell)


def parse_target(ctx, arg, cell_only=False):
    a = arg.strip().rstrip('/')
    if not a:
        raise Stop('Name a cell as LIB/CELL.', 2)
    if os.path.isabs(a):
        rel = os.path.relpath(os.path.realpath(a), os.path.realpath(ctx.root))
        if rel == '..' or rel.startswith('../'):
            raise Stop('%s is not inside this project (%s).' % (arg, ctx.root), 2)
        u = dir_unit(rel)
    elif (re.match(r'^[^/]+/[^/]+$', a) and not a.startswith('analog/')
          and not os.path.exists(os.path.join(ctx.root, a))):
        u = ('cell', a.split('/')[0], a.split('/')[1])
    else:
        rel = os.path.normpath(a)
        u = unit_of(rel) if os.path.isfile(os.path.join(ctx.root, rel)) else dir_unit(rel)
    if cell_only and u[0] != 'cell':
        raise Stop('Name a cell as LIB/CELL (for example MyLib/BGR), not "%s".' % arg, 2)
    return u


def need_lib(ctx, u):
    if not os.path.isdir(os.path.join(ctx.root, LIBS, u[1])):
        raise Stop('There is no library %s in this project (looked in %s).'
                   % (u[1], os.path.join(ctx.root, LIBS)))


# ----------------------------------------------------------------- status

def status_of(xy):
    if xy in ('DD', 'AU', 'UD', 'UA', 'DU', 'AA', 'UU'):
        return 'conflict'
    if xy == '??':
        return 'untracked'
    if xy[0] == 'A':
        return 'added'
    if 'D' in xy:
        return 'deleted'
    return 'modified'


def file_changes(ctx):
    """[(path, status)] for every changed, untracked or conflicted file."""
    items = ctx.git('status', '--porcelain=v1', '-z', '--untracked-files=all').out.split('\0')
    res, i = [], 0
    while i < len(items):
        e = items[i]
        i += 1
        if len(e) < 4:
            continue
        xy, path = e[:2], e[3:]
        if xy[0] in 'RC':
            orig = items[i] if i < len(items) else ''
            i += 1
            if xy[0] == 'R' and orig:
                res.append((orig, 'deleted'))
            res.append((path, 'added'))
        elif xy != '!!':
            res.append((path, status_of(xy)))
    return res


def unit_changes(files):
    groups = {}
    for path, st in files:
        u = unit_of(path)
        groups.setdefault(unit_path(u), (u, set()))[1].add(st)
    res = []
    for up in sorted(groups):
        u, sts = groups[up]
        if 'conflict' in sts:
            st = 'conflict'
        elif len(sts) == 1:
            st = sts.pop()
        else:
            st = 'modified'
        res.append((u, st))
    return res


def unit_dict(u, extra=None):
    d = {'kind': u[0], 'path': unit_path(u),
         'lib': u[1] if u[0] == 'cell' else None,
         'cell': u[2] if u[0] == 'cell' else None}
    if extra:
        d.update(extra)
    return d


def branch(ctx):
    r = ctx.git('symbolic-ref', '--short', '-q', 'HEAD', check=False)
    return r.out.strip() or None


def remotes(ctx):
    return ctx.git('remote').out.split()


def remote_name(ctx):
    b = branch(ctx)
    r = ctx.config('branch.%s.remote' % b) if b else ''
    if r and r != '.':
        return r
    rs = remotes(ctx)
    return 'origin' if 'origin' in rs else (rs[0] if len(rs) == 1 else None)


def upstream(ctx):
    r = ctx.git('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}', check=False)
    if r.rc == 0 and r.out.strip():
        return r.out.strip()
    b, rem = branch(ctx), remote_name(ctx)
    if b and rem and ctx.git('rev-parse', '--verify', '-q', 'refs/remotes/%s/%s' % (rem, b),
                             check=False).rc == 0:
        return '%s/%s' % (rem, b)
    return None


def counts(ctx, up):
    if not up:
        return 0, 0
    r = ctx.git('rev-list', '--left-right', '--count', 'HEAD...' + up, check=False)
    try:
        a, b = r.out.split()
        return int(a), int(b)
    except ValueError:
        return 0, 0


def behind_work(ctx, up):
    """Incoming commits that change design files, not only who edits which
    cell (a claimed-and-released edit is 3 commits, 1 of them work)."""
    r = ctx.git('rev-list', '--count', 'HEAD..' + up, '--', '.', ':(exclude)' + CLAIMS,
                check=False)
    try:
        return int(r.out.strip())
    except ValueError:
        return 0


def in_progress(ctx):
    if os.path.exists(ctx.git_path('MERGE_HEAD')):
        return 'merge'
    if os.path.isdir(ctx.git_path('rebase-merge')) or os.path.isdir(ctx.git_path('rebase-apply')):
        return 'rebase'
    return None


def last_fetch(ctx):
    try:
        return int(os.path.getmtime(ctx.git_path('FETCH_HEAD')))
    except OSError:
        return None


def no_in_progress(ctx):
    st = in_progress(ctx)
    if st:
        raise Stop('Git is in the middle of a %s that was started outside Forge. Choose a version '
                   'for each conflicting cell with "forge sync resolve LIB/CELL --mine|--theirs", '
                   'or cancel it in a terminal with: git %s --abort' % (st, st))


# --------------------------------------------------------- open cells

def lock_fields(path):
    d = {}
    try:
        with open(path, 'rb') as f:
            for line in f.read().decode('utf-8', 'replace').splitlines():
                parts = line.split(None, 1)
                if len(parts) == 2 and parts[0] not in d:
                    d[parts[0]] = parts[1].strip()
    except OSError:
        pass
    return d


def process_alive(pid, created, now):
    p = subprocess.run(['ps', '-o', 'etimes=', '-p', str(pid)], stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL)
    s = p.stdout.decode().strip()
    if p.returncode != 0 or not s.isdigit():
        return False
    # Same rule as clear-stale-locks.sh: a process that started after the
    # lock's recorded creation time is a reused PID.
    if created.isdigit():
        return (now - int(s)) - int(created) < 10
    return True


def open_cells(ctx):
    """This user's live Virtuoso edit locks (.cdslck) inside the checkout's
    analog/libs. Live = this host and the process is alive (other hosts only
    with FORGE_KEEP_REMOTE_LOCKS=1). Stale locks are ignored, not deleted."""
    base = os.path.join(ctx.root, LIBS)
    res, seen, now, uid = [], set(), int(time.time()), os.getuid()
    if not os.path.isdir(base):
        return res
    for dirpath, dirs, files in os.walk(base):
        dirs.sort()
        for name in sorted(files):
            if not name.endswith('.cdslck'):
                continue
            full = os.path.join(dirpath, name)
            parts = os.path.relpath(full, base).split(os.sep)
            if len(parts) < 3:
                continue  # a library-level lock, not a cell
            try:
                if os.lstat(full).st_uid != uid:
                    continue
            except OSError:
                continue
            f = lock_fields(full)
            if f.get('LoginName') != ctx.user:
                continue
            host = f.get('HostName', '').split('.')[0]
            pid = f.get('ProcessIdentifier', '')
            if not host or not pid.isdigit():
                continue
            if host == ctx.host:
                if not process_alive(int(pid), f.get('ProcessCreationTime_UTC', ''), now):
                    continue
            elif not ctx.keep_remote:
                continue
            view = parts[2] if len(parts) > 3 else None
            key = (parts[0], parts[1], view)
            if key in seen:
                continue
            seen.add(key)
            res.append({'lib': parts[0], 'cell': parts[1], 'view': view,
                        'host': host, 'pid': int(pid)})
    return res


def open_units(ctx):
    return {cell_key(o['lib'], o['cell']): o for o in open_cells(ctx)}


def guard_open(ctx, upaths, why):
    opened = open_units(ctx)
    hit = sorted(up for up in upaths if up in opened)
    if hit:
        views = ['%s (%s)' % (upath_name(up), opened[up]['view'] or 'cell') for up in hit]
        raise refuse('Save and close %s in Virtuoso, then try again. %s'
                     % (join_names(views), why))


# ------------------------------------------------------------ claims

def parse_claim(text):
    d = {}
    for line in text.splitlines():
        k, sep, v = line.partition('=')
        if sep:
            d[k.strip()] = v.strip()
    try:
        since = int(d.get('since') or 0)
    except ValueError:
        since = 0
    holder = d.get('user', '')
    return {'holder': holder, 'name': d.get('name') or holder, 'email': d.get('email', ''),
            'since': since, 'host': d.get('host', '')}


def claims_worktree(ctx):
    base = os.path.join(ctx.root, CLAIMS)
    res = {}
    if not os.path.isdir(base):
        return res
    for lib in sorted(os.listdir(base)):
        ld = os.path.join(base, lib)
        if not os.path.isdir(ld) or lib.startswith('.'):
            continue
        for cell in sorted(os.listdir(ld)):
            f = os.path.join(ld, cell)
            if os.path.isfile(f) and not cell.startswith('.'):
                with open(f, 'rb') as fh:
                    res[cell_key(lib, cell)] = parse_claim(fh.read().decode('utf-8', 'replace'))
    return res


def claims_tree(ctx, rev):
    res = {}
    r = ctx.git('ls-tree', '-r', '-z', '--name-only', rev, '--', CLAIMS, check=False)
    if r.rc != 0:
        return res
    for path in r.out.split('\0'):
        p = path.split('/')
        if len(p) != 4 or p[2].startswith('.') or p[3].startswith('.'):
            continue
        blob = ctx.git('cat-file', '-p', '%s:%s' % (rev, path), check=False)
        if blob.rc == 0:
            res[cell_key(p[2], p[3])] = parse_claim(blob.out)
    return res


def iso_epoch(s):
    m = re.match(r'(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|[+-]\d\d:?\d\d)?', s or '')
    if not m:
        return 0
    dt = datetime.datetime(*[int(x) for x in m.groups()[:6]])
    off = 0
    tz = m.group(7)
    if tz and tz != 'Z':
        tz = tz.replace(':', '')
        off = (int(tz[1:3]) * 60 + int(tz[3:5])) * 60 * (1 if tz[0] == '+' else -1)
    return int((dt - datetime.datetime(1970, 1, 1)).total_seconds()) - off


def lfs_claims(ctx, local=False):
    """Git LFS locks on analog/claims/<lib>/<cell> paths. UNTESTED (no git-lfs, no GitHub here)."""
    if local:
        r = ctx.git('lfs', 'locks', '--local', '--json', check=False)
        data = {'ours': json.loads(r.out or '[]') if r.rc == 0 else [], 'theirs': []}
    else:
        r = ctx.git('lfs', 'locks', '--verify', '--json', check=False)
        if r.rc != 0:
            raise Stop('Could not read the Git LFS locks from GitHub: %s' % git_detail(r))
        data = json.loads(r.out or '{}')
    res = {}
    for side in ('ours', 'theirs'):
        for lock in data.get(side) or []:
            p = (lock.get('path') or '').split('/')
            if len(p) != 4 or '/'.join(p[:2]) != CLAIMS:
                continue
            owner = (lock.get('owner') or {}).get('name', '')
            res[cell_key(p[2], p[3])] = {
                'holder': ctx.user if side == 'ours' else owner, 'name': owner or ctx.user,
                'email': '', 'since': iso_epoch(lock.get('locked_at')), 'host': '',
                'mine': side == 'ours', 'id': lock.get('id')}
    return res


def current_claims(ctx, rev=None, local=False):
    """Claims keyed by cell path; rev reads a commit instead of the working tree."""
    if ctx.backend == 'lfs':
        return lfs_claims(ctx, local=local)
    return claims_tree(ctx, rev) if rev else claims_worktree(ctx)


def is_mine(ctx, c):
    return c.get('mine', c.get('holder') == ctx.user)


def who(c):
    if c.get('holder') and c.get('name') and c['name'] != c['holder']:
        return '%s (%s)' % (c['name'], c['holder'])
    return c.get('name') or c.get('holder') or 'someone'


def when(epoch):
    return time.strftime('%Y-%m-%d %H:%M', time.localtime(epoch)) if epoch else 'an unknown time'


def claim_file(u):
    return '%s/%s/%s' % (CLAIMS, u[1], u[2])


# -------------------------------------------------------- permissions

def apply_permissions(ctx):
    """Tracked files of cells not claimed by this user are read-only (files,
    not folders); files of the user's claimed cells are writable. Cells open
    in Virtuoso are left alone until they are closed."""
    files = ctx.git('ls-files', '-z', '--', LIBS, check=False).out.split('\0')
    try:
        mine = {k for k, c in current_claims(ctx, local=True).items() if is_mine(ctx, c)}
    except Stop:
        mine = set()
    opened = open_units(ctx)
    umask = os.umask(0)
    os.umask(umask)
    wbits = 0o222 & ~umask
    done = set()
    for f in files:
        if not f or f in done:
            continue
        done.add(f)
        u = unit_of(f)
        if u[0] != 'cell':
            continue
        key = unit_path(u)
        full = os.path.join(ctx.root, f)
        try:
            st = os.lstat(full)
        except OSError:
            continue
        if not (st.st_mode & 0o170000 == 0o100000):
            continue
        mode = st.st_mode & 0o7777
        if key in mine:
            new = mode | wbits
        elif key in opened:
            continue
        else:
            new = mode & ~0o222
        if new != mode:
            try:
                os.chmod(full, new)
            except OSError:
                pass


def set_cell_writable(ctx, u, writable):
    umask = os.umask(0)
    os.umask(umask)
    for f in ctx.git('ls-files', '-z', '--', unit_path(u)).out.split('\0'):
        full = os.path.join(ctx.root, f)
        if not f or not os.path.isfile(full) or os.path.islink(full):
            continue
        mode = os.stat(full).st_mode & 0o7777
        os.chmod(full, (mode | (0o222 & ~umask)) if writable else (mode & ~0o222))


# ------------------------------------------------------------ fetch / pull

NET_HELP = ('Check your internet connection. If GitHub asks who you are, set up access '
            'once with: forge github-ssh')


def connect(ctx):
    rem = remote_name(ctx)
    if not rem:
        raise Stop('This project is not connected to GitHub yet (no remote). '
                   'Ask your project lead for the repository address.')
    if not branch(ctx):
        raise Stop('This checkout is not on a branch (detached HEAD). Ask for help, '
                   'or in a terminal run: git switch main')
    return rem


def fetch(ctx, rem):
    r = ctx.git('fetch', '--quiet', '--prune', rem, check=False)
    if r.rc != 0:
        raise Stop('Could not get the latest changes from GitHub. %s (Git said: %s)'
                   % (NET_HELP, git_detail(r)))


def changed_between(ctx, a, b):
    r = ctx.git('diff', '--name-only', '-z', '--no-renames', a, b, check=False)
    return [p for p in r.out.split('\0') if p]


def unmerged_paths(ctx):
    r = ctx.git('diff', '--name-only', '-z', '--diff-filter=U', check=False)
    return sorted(set(p for p in r.out.split('\0') if p))


def state_file(ctx, name):
    return os.path.join(ctx.state_dir(), name)


def load_json(ctx, name, default):
    try:
        with open(state_file(ctx, name), encoding='utf-8') as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save_json(ctx, name, data):
    path = state_file(ctx, name)
    if not data:
        if os.path.exists(path):
            os.remove(path)
        return
    tmp = path + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False)
    os.rename(tmp, path)


def pending_conflicts(ctx):
    """Cells/files waiting for a --mine/--theirs choice, as status dicts."""
    data = load_json(ctx, 'conflicts.json', [])
    return [d for d in data if isinstance(d, dict) and 'path' in d]


def abort_op(ctx, state):
    r = ctx.git(state, '--abort', check=False)
    if r.rc != 0 or in_progress(ctx):
        raise Stop('Git could not undo an unfinished %s (%s). Do not edit files; ask for help.'
                   % (state, git_detail(r)))


def tree_has(ctx, rev, path):
    r = ctx.git('ls-tree', '-r', '-z', '--name-only', rev, '--', path, check=False)
    return [p for p in r.out.split('\0') if p] if r.rc == 0 else []


def take_side(ctx, state, up, side):
    """Make the whole cell (or file) `up` equal to one side of the conflict."""
    if state == 'merge':
        mine, theirs = 'HEAD', 'MERGE_HEAD'
    else:  # while rebasing, HEAD is GitHub's history and REBASE_HEAD is your commit
        mine, theirs = 'REBASE_HEAD', 'HEAD'
    rev = mine if side == 'mine' else theirs
    names = set(tree_has(ctx, mine, up)) | set(tree_has(ctx, theirs, up))
    names |= set(p for p in ctx.git('ls-files', '-z', '--', up).out.split('\0') if p)
    for n in names:
        full = os.path.join(ctx.root, n)
        if os.path.lexists(full) and not os.path.isdir(full):
            os.remove(full)
    ctx.git('rm', '-r', '-q', '--cached', '--ignore-unmatch', '--', up)
    if tree_has(ctx, rev, up):
        ctx.git('checkout', rev, '--', up)


def continue_op(ctx, state):
    if state == 'merge':
        return ctx.git('commit', '--no-edit', '-q', '--no-verify', check=False)
    if ctx.git('diff', '--cached', '--quiet', 'HEAD', check=False).rc == 0:
        return ctx.git('rebase', '--skip', check=False)
    return ctx.git('rebase', '--continue', check=False, env={'GIT_EDITOR': 'true'})


def finish(ctx, r, choices, may_abort=True):
    """Drive a stopped merge/rebase to the end with the saved per-cell choices.
    Returns the conflicting cells that still need a choice ([] = finished).
    With may_abort the operation is undone when a choice is missing."""
    for _ in range(10000):
        state = in_progress(ctx)
        if state is None:
            if r.rc != 0:
                raise Stop('Could not combine your work with GitHub\'s: %s' % git_detail(r))
            return []
        conflicted = unmerged_paths(ctx)
        if not conflicted:
            if may_abort:
                abort_op(ctx, state)
                raise Stop('Could not combine your work with GitHub\'s: %s. Nothing was changed.'
                           % git_detail(r))
            r = continue_op(ctx, state)
            continue
        units = {}
        for p in conflicted:
            units[unit_path(unit_of(p))] = unit_of(p)
        missing = [units[up] for up in sorted(units) if up not in choices]
        if missing:
            if may_abort:
                abort_op(ctx, state)
            return missing
        for up in sorted(units):
            take_side(ctx, state, up, choices[up])
        r = continue_op(ctx, state)
    raise Stop('Git kept stopping while combining changes. Ask for help.')


def conflict_message(missing, prefix=''):
    names = [unit_name(u) for u in missing]
    lines = [prefix + 'You and someone else both changed: %s.' % join_names(names),
             'Nothing was lost and nothing was changed yet. Choose which version to keep '
             '(the Forge Silicon Design Hub asks you: Keep mine or Keep theirs), or in a terminal:']
    for n in names:
        lines.append('  forge sync resolve %s --mine     keep your version' % n)
        lines.append('  forge sync resolve %s --theirs   keep the version on GitHub' % n)
    return '\n'.join(lines)


def do_pull(ctx, rem=None, do_fetch=True):
    """Fetch and bring in GitHub's changes. Returns the number of new commits."""
    no_in_progress(ctx)
    rem = rem or connect(ctx)
    if do_fetch:
        fetch(ctx, rem)
    up = upstream(ctx)
    ahead, behind = counts(ctx, up)
    ctx.pull_work = behind_work(ctx, up) if behind else 0
    if behind == 0:
        save_json(ctx, 'conflicts.json', [])
        apply_permissions(ctx)
        return 0
    base = ctx.git('merge-base', 'HEAD', up).out.strip()
    incoming = changed_between(ctx, base, up)
    files = file_changes(ctx)
    dirty_paths = set(p for p, _ in files)
    tracked_dirty = any(st != 'untracked' for _, st in files)
    # Rebase needs a clean tree; with unshared edits a merge leaves them untouched.
    mode = 'ff' if ahead == 0 else ('merge' if tracked_dirty else 'rebase')

    overlap = sorted(set(unit_path(unit_of(p)) for p in incoming if p in dirty_paths))
    if overlap:
        names = join_names(upath_name(u) for u in overlap)
        raise refuse('Someone else changed %s, and you have changes there that are not shared '
                     'yet. Share your work first (Forge then asks which version to keep), or '
                     'discard your changes to %s.' % (names, names))
    touched = set(unit_path(unit_of(p)) for p in incoming)
    if mode == 'rebase':
        touched |= set(unit_path(unit_of(p)) for p in changed_between(ctx, base, 'HEAD'))
    guard_open(ctx, touched, 'Getting the latest changes would replace them.')

    os.environ['FORGE_SYNC_ACTIVE'] = '1'
    GIT_ENV['FORGE_SYNC_ACTIVE'] = '1'
    if mode == 'ff':
        r = ctx.git('merge', '--ff-only', '-q', up, check=False)
        if r.rc != 0:
            raise Stop('Could not get the latest changes: %s' % git_detail(r))
        missing = []
    else:
        if mode == 'rebase':
            r = ctx.git('rebase', '-q', up, check=False)
        else:
            r = ctx.git('merge', '-q', '--no-ff', '--no-edit', '--no-verify', '-m',
                        'Combine my work with the latest from GitHub', up, check=False)
        choices = load_json(ctx, 'choices.json', {})
        missing = finish(ctx, r, choices)
    apply_permissions(ctx)
    if missing:
        save_json(ctx, 'conflicts.json', [unit_dict(u) for u in missing])
        raise Stop(conflict_message(missing))
    save_json(ctx, 'conflicts.json', [])
    save_json(ctx, 'choices.json', {})
    return behind


def push(ctx, rem):
    b = branch(ctx)
    args = ['push']  # not -q: it hides the per-ref "[rejected]" lines
    if not upstream(ctx):
        args.append('-u')
    r = ctx.git(*(args + [rem, 'HEAD:refs/heads/%s' % b]), check=False)
    if r.rc == 0:
        return 'ok'
    text = r.err + '\n' + r.out
    if HOOK_MARK in text:
        body = text[text.index(HOOK_MARK):].splitlines()
        body = [l for l in body if l.strip() and not l.startswith('error:')]
        raise refuse('\n'.join(body))
    # Someone else pushed first (GitHub: "fetch first"; a race inside the
    # server: "cannot lock ref" / "failed to update ref" / "incorrect old value").
    if re.search(r'\[rejected\]|non-fast-forward|fetch first|stale info|cannot lock ref|'
                 r'failed to update ref|incorrect old value', text):
        return 'rejected'
    raise Stop('Could not send your work to GitHub. %s (Git said: %s)' % (NET_HELP, git_detail(r)))


def need_identity(ctx):
    if not ctx.config('user.name') or not ctx.config('user.email'):
        raise Stop('Git does not know your name and email yet. Run "forge github-ssh" once '
                   '(it asks for them), then try again.')


def commit_paths(ctx, paths, msg):
    """Commit exactly `paths` (adds, edits and deletions). False if nothing changed."""
    staged = [p for p in ctx.git('diff', '--cached', '--name-only', '-z').out.split('\0') if p]
    inside = lambda p: any(p == q or p.startswith(q.rstrip('/') + '/') for q in paths)
    others = [p for p in staged if not inside(p)]
    if others:
        ctx.git('reset', '-q', '--', *others)
    present = [p for p in paths if os.path.lexists(os.path.join(ctx.root, p)) or
               ctx.git('ls-files', '--', p).out.strip()]
    if present:
        ctx.git('add', '-A', '--', *present)
    if ctx.git('diff', '--cached', '--quiet', check=False).rc == 0:
        return False
    ctx.git('commit', '-q', '--no-verify', '-m', msg)
    return True


def undo_last_commit(ctx, path, restore):
    """Drop the claim/release commit on top; restore=True puts the file back."""
    ctx.git('reset', '-q', '--soft', 'HEAD~1')
    ctx.git('reset', '-q', '--', path)
    full = os.path.join(ctx.root, path)
    if restore:
        ctx.git('checkout', 'HEAD', '--', path)
    elif os.path.exists(full):
        os.remove(full)


# ----------------------------------------------------------------- sync

def cmd_status(ctx, a):
    fetch_error = None
    if a.fetch:
        rem = remote_name(ctx)
        if rem:
            try:
                fetch(ctx, rem)
            except Stop as e:
                fetch_error = e.msg
                say(e.msg)
    # Git runs no hook on reset, stash or checkout -- FILE, which leave other
    # people's cells writable; the Hub asks for status every minute, so the
    # read-only modes heal here.
    apply_permissions(ctx)
    up = upstream(ctx)
    ahead, behind = counts(ctx, up)
    changes = unit_changes(file_changes(ctx))
    data = {
        'branch': branch(ctx), 'upstream': up, 'ahead': ahead, 'behind': behind,
        'behind_work': behind_work(ctx, up) if behind else 0,
        'dirty': bool(changes),
        'changes': [unit_dict(u, {'status': st}) for u, st in changes],
        'open_cells': open_cells(ctx), 'in_progress': in_progress(ctx),
        'last_fetch': last_fetch(ctx),
        'pending_conflicts': pending_conflicts(ctx),
        'backend': ctx.backend, 'fetch_error': fetch_error,
    }
    if a.json:
        emit_json(data)
        return 0
    out('Branch %s%s: %d to share, %d to get%s.' % (
        data['branch'] or '(none)', ' (GitHub: %s)' % up if up else ' (not on GitHub yet)',
        ahead, behind, '' if data['last_fetch'] else ' (never checked)'))
    if data['in_progress']:
        out('Unfinished %s in progress.' % data['in_progress'])
    if changes:
        out('Changes not shared yet:')
        for u, st in changes:
            out('  %-9s %s' % (st, unit_name(u)))
    elif ahead:
        out('No new edits; saved work is waiting to be shared (forge sync share).')
    else:
        out('No changes to share.')
    if data['pending_conflicts']:
        out('Waiting for your choice (forge sync resolve): %s'
            % join_names(upath_name(d['path']) for d in data['pending_conflicts']))
    if data['open_cells']:
        out('Open in Virtuoso: %s' % join_names(
            '%s/%s (%s)' % (o['lib'], o['cell'], o['view'] or 'cell') for o in data['open_cells']))
    return 0


def cmd_pull(ctx, a):
    n = do_pull(ctx)
    work = getattr(ctx, 'pull_work', n)
    if not n:
        say('Already up to date.')
    elif work == n:
        say('You have the latest changes (%d new).' % n)
    elif work:
        say('You have the latest changes (%d new, plus %d update%s of who edits which cell).'
            % (work, n - work, '' if n - work == 1 else 's'))
    else:
        say('You have the latest changes (only who edits which cell changed).')
    return 0


def cmd_share(ctx, a):
    no_in_progress(ctx)
    rem = connect(ctx)
    fetch(ctx, rem)
    files = file_changes(ctx)
    if a.paths:
        targets = [unit_path(parse_target(ctx, p)) for p in a.paths]
        files = [(p, st) for p, st in files if unit_path(unit_of(p)) in targets]
    sel_units = {}
    for p, _ in files:
        sel_units[unit_path(unit_of(p))] = unit_of(p)
    sel = sorted(sel_units)
    up = upstream(ctx)
    claims = current_claims(ctx)
    if up and ctx.backend == 'claims':
        claims.update(current_claims(ctx, rev=up))
    blocked = [(u, claims[u]) for u in sel if u in claims and not is_mine(ctx, claims[u])]
    if blocked:
        raise refuse('\n'.join(
            '%s is being edited by %s. Only they can share changes to it; ask them to click '
            'Done editing, then throw away your changes to %s (Sync tab) and choose Edit a cell.'
            % (upath_name(u), who(c), upath_name(u)) for u, c in blocked))
    guard_open(ctx, [u for u in sel if sel_units[u][0] == 'cell'],
               'Unsaved edits are not shared.')
    if sel:
        need_identity(ctx)
        commit_paths(ctx, sel, a.message)
    ahead, _ = counts(ctx, up)
    if not sel and ahead == 0 and up:
        say('Nothing to share: you have no changes.')
        return 0
    for attempt in range(2):
        do_pull(ctx, rem, do_fetch=attempt > 0)
        result = push(ctx, rem)
        if result == 'ok':
            break
    else:
        raise Stop('Someone else shared at the same moment. Wait a minute and try again.')
    apply_permissions(ctx)
    say('Shared with your team: %s.' % join_names(upath_name(u) for u in sel)
        if sel else 'Shared your earlier saved work with your team.')
    return 0


def cmd_discard(ctx, a):
    u = parse_target(ctx, a.target)
    if not a.yes:
        raise Stop('This throws away your unshared changes to %s. Add --yes to confirm.'
                   % unit_name(u), 2)
    no_in_progress(ctx)
    up = unit_path(u)
    guard_open(ctx, [up] if u[0] == 'cell' else [], 'Discarding would replace it.')
    ctx.git('reset', '-q', '--', up, check=False)
    if tree_has(ctx, 'HEAD', up):
        ctx.git('checkout', 'HEAD', '--', up)
    ctx.git('clean', '-fdq', '--', up)
    apply_permissions(ctx)
    say('Discarded your changes to %s.' % unit_name(u))
    return 0


def cmd_resolve(ctx, a):
    if a.mine == a.theirs:
        raise Stop('Say which version to keep: --mine or --theirs.', 2)
    side = 'mine' if a.mine else 'theirs'
    u = parse_target(ctx, a.target)
    up = unit_path(u)
    state = in_progress(ctx)
    if state:
        conflicted = set(unit_path(unit_of(p)) for p in unmerged_paths(ctx))
    else:
        conflicted = set(d['path'] for d in pending_conflicts(ctx))
    if up not in conflicted:
        raise Stop('%s has no conflict to resolve.' % unit_name(u))
    guard_open(ctx, [up], 'Choosing a version would replace it.')
    choices = load_json(ctx, 'choices.json', {})
    choices[up] = side
    save_json(ctx, 'choices.json', choices)
    kept = 'Kept %s version of %s.' % ('your' if side == 'mine' else 'the GitHub', unit_name(u))
    os.environ['FORGE_SYNC_ACTIVE'] = '1'
    GIT_ENV['FORGE_SYNC_ACTIVE'] = '1'
    if state:  # started outside forge: finish it in place, never abort it
        missing = finish(ctx, Res(1, '', ''), choices, may_abort=False)
        apply_permissions(ctx)
        if missing:
            save_json(ctx, 'conflicts.json', [unit_dict(m) for m in missing])
            say('%s Still to choose: %s.' % (kept, join_names(unit_name(m) for m in missing)))
            return 0
        save_json(ctx, 'choices.json', {})
        save_json(ctx, 'conflicts.json', [])
    else:
        try:
            do_pull(ctx)
        except Stop as e:
            missing = pending_conflicts(ctx)
            if e.code == 1 and missing:
                say('%s Still to choose: %s.' % (kept, join_names(upath_name(m['path'])
                                                                    for m in missing)))
                return 0
            raise
    ahead, _ = counts(ctx, upstream(ctx))
    say(kept + (' Click Share my work (forge sync share) to send it to GitHub.' if ahead else ''))
    return 0


def cmd_log(ctx, a):
    args = ['log', '-n', str(a.n), '--format=%x1e%H%x1f%h%x1f%an%x1f%at%x1f%s', '--name-only']
    if a.target:
        args += ['--', unit_path(parse_target(ctx, a.target))]
    r = ctx.git(*args, check=False)
    entries = []
    for chunk in r.out.split('\x1e'):
        if not chunk.strip():
            continue
        lines = chunk.split('\n')
        h = lines[0].split('\x1f')
        if len(h) < 5:
            continue
        cells = []
        for p in lines[1:]:
            u = unit_of(p.strip())
            if p.strip() and u[0] == 'cell' and unit_name(u) not in cells:
                cells.append(unit_name(u))
        entries.append({'commit': h[0], 'short': h[1], 'author': h[2],
                        'date': int(h[3] or 0), 'subject': h[4], 'cells': cells})
    if a.json:
        emit_json(entries)
    else:
        for e in entries:
            out('%s  %s  %-18s %s%s' % (e['short'], when(e['date']), e['author'], e['subject'],
                                        '  [%s]' % ', '.join(e['cells']) if e['cells'] else ''))
    return 0


# ----------------------------------------------------------------- cells

def cmd_cell_list(ctx, a):
    if a.fetch and ctx.backend == 'claims':
        rem = remote_name(ctx)
        if rem:
            fetch(ctx, rem)
        up = upstream(ctx)
        claims = current_claims(ctx, rev=up) if up else current_claims(ctx)
    else:
        claims = current_claims(ctx)
    rows = []
    for key in sorted(claims):
        c, u = claims[key], dir_unit(key)
        rows.append({'lib': u[1], 'cell': u[2], 'holder': c['holder'], 'name': c['name'],
                     'since': c['since'], 'mine': bool(is_mine(ctx, c))})
    if a.json:
        emit_json(rows)
    elif not rows:
        out('Nobody is editing any cell.')
    else:
        for r_ in rows:
            out('%-30s %s since %s%s' % ('%s/%s' % (r_['lib'], r_['cell']), r_['name'],
                                        when(r_['since']), '  (you)' if r_['mine'] else ''))
    return 0


def held_by_other(ctx, u, claims):
    c = claims.get(unit_path(u))
    if c and not is_mine(ctx, c):
        return refuse('%s is being edited by %s since %s. Ask them to click Done editing, '
                      'then try again.' % (unit_name(u), who(c), when(c['since'])))
    return None


def push_with_retry(ctx, rem, after_pull_check=None):
    for _ in range(3):
        result = push(ctx, rem)
        if result == 'ok':
            return True
        do_pull(ctx, rem)
        if after_pull_check:
            after_pull_check()
    return False


def cmd_cell_edit(ctx, a):
    u = parse_target(ctx, a.target, cell_only=True)
    rem = connect(ctx)
    do_pull(ctx, rem)
    need_lib(ctx, u)
    if ctx.backend == 'lfs':
        return lfs_edit(ctx, u)
    claims = current_claims(ctx)
    c = claims.get(unit_path(u))
    if c and is_mine(ctx, c):
        set_cell_writable(ctx, u, True)
        say('You are already editing %s.' % unit_name(u))
        return 0
    need_identity(ctx)
    path = claim_file(u)
    full = os.path.join(ctx.root, path)
    for _ in range(3):
        err = held_by_other(ctx, u, current_claims(ctx))
        if err:
            raise err
        if not os.path.isdir(os.path.dirname(full)):
            os.makedirs(os.path.dirname(full))
        with open(full, 'w', encoding='utf-8') as f:
            f.write('user=%s\nname=%s\nemail=%s\nsince=%d\nhost=%s\n' % (
                ctx.user, ctx.config('user.name'), ctx.config('user.email'),
                int(time.time()), ctx.host))
        commit_paths(ctx, [path], 'Edit %s (claimed by %s)' % (unit_name(u), ctx.user))
        try:
            result = push(ctx, rem)
        except Stop:
            undo_last_commit(ctx, path, restore=False)
            raise
        if result == 'ok':
            set_cell_writable(ctx, u, True)
            say('You can now edit %s. Click Done editing when you finish.' % unit_name(u))
            return 0
        # Someone pushed first: drop our claim, get theirs, look again.
        undo_last_commit(ctx, path, restore=False)
        do_pull(ctx, rem)
    raise Stop('GitHub is busy with other changes. Wait a minute and try again.')


def cmd_cell_done(ctx, a):
    u = parse_target(ctx, a.target, cell_only=True)
    if a.share and not a.message:
        raise Stop('Describe your changes: forge cell done %s --share -m "what you changed"'
                   % unit_name(u), 2)
    rem = connect(ctx)
    claims = current_claims(ctx)
    if ctx.backend == 'claims':  # GitHub's claims are the truth
        fetch(ctx, rem)
        up = upstream(ctx)
        if up:
            claims = current_claims(ctx, rev=up)
    c = claims.get(unit_path(u))
    if not c or not is_mine(ctx, c):
        err = held_by_other(ctx, u, claims)
        apply_permissions(ctx)
        if err:
            raise refuse('%s is being edited by %s, not by you.' % (unit_name(u), who(c)))
        say('You are not editing %s; nothing to release.' % unit_name(u))
        return 0
    guard_open(ctx, [unit_path(u)], 'Then click Done editing again.')
    dirty = [p for p, _ in file_changes(ctx) if unit_path(unit_of(p)) == unit_path(u)]
    if dirty:
        if a.share:
            ns = argparse.Namespace(message=a.message, paths=[unit_name(u)])
            cmd_share(ctx, ns)
        elif a.discard:
            cmd_discard(ctx, argparse.Namespace(target=unit_name(u), yes=True))
        else:
            raise refuse('You have changes to %s that are not shared. To share them, choose '
                         'Done editing again and describe what you changed (forge cell done %s '
                         '--share -m NOTE); to drop them, use Throw away this change on the Sync '
                         'tab (forge sync discard %s).' % ((unit_name(u),) * 3))
    if ctx.backend == 'lfs':
        return lfs_unlock(ctx, u, force=False)
    path = claim_file(u)
    ctx.git('rm', '-q', '--', path)
    commit_paths(ctx, [path], 'Done editing %s' % unit_name(u))
    try:
        ok = push_with_retry(ctx, rem)
    except Stop:
        if not os.path.exists(os.path.join(ctx.root, path)):
            undo_last_commit(ctx, path, restore=True)
        raise
    if not ok:
        undo_last_commit(ctx, path, restore=True)
        raise Stop('GitHub is busy with other changes. Wait a minute and try again.')
    set_cell_writable(ctx, u, False)
    say('Done: %s is free for others to edit.' % unit_name(u))
    return 0


def cmd_cell_release(ctx, a):
    u = parse_target(ctx, a.target, cell_only=True)
    if not a.force or not (a.reason or '').strip():
        raise Stop('Releasing someone else\'s cell needs --force and --reason "why".', 2)
    rem = connect(ctx)
    do_pull(ctx, rem)
    if ctx.backend == 'lfs':
        return lfs_unlock(ctx, u, force=True)
    path = claim_file(u)
    c = current_claims(ctx).get(unit_path(u))
    if not c:
        say('Nobody is editing %s; nothing to release.' % unit_name(u))
        return 0
    need_identity(ctx)
    ctx.git('rm', '-q', '--', path)
    commit_paths(ctx, [path], 'Release %s held by %s (released by %s): %s'
                 % (unit_name(u), who(c), ctx.user, a.reason.strip()))
    try:
        ok = push_with_retry(ctx, rem)
    except Stop:
        if not os.path.exists(os.path.join(ctx.root, path)):
            undo_last_commit(ctx, path, restore=True)
        raise
    if not ok:
        undo_last_commit(ctx, path, restore=True)
        raise Stop('GitHub is busy with other changes. Wait a minute and try again.')
    apply_permissions(ctx)
    say('Released %s (was held by %s).' % (unit_name(u), who(c)))
    return 0


# --- Git LFS back end (UNTESTED: git-lfs is not installed here and it needs
# a GitHub remote). Locks the path analog/claims/<lib>/<cell>; the file need
# not exist. Whether GitHub accepts locks on paths not stored in LFS is
# unverified (docs/dev/status.md).

def lfs_edit(ctx, u):
    path = claim_file(u)
    r = ctx.git('lfs', 'lock', '--json', path, check=False)
    if r.rc != 0:
        err = held_by_other(ctx, u, lfs_claims(ctx))
        if err:
            raise err
        raise Stop('Could not lock %s with Git LFS: %s' % (unit_name(u), git_detail(r)))
    set_cell_writable(ctx, u, True)
    say('You can now edit %s. Click Done editing when you finish.' % unit_name(u))
    return 0


def lfs_unlock(ctx, u, force):
    args = ['lfs', 'unlock', claim_file(u)] + (['--force'] if force else [])
    r = ctx.git(*args, check=False)
    if r.rc != 0:
        raise Stop('Could not unlock %s with Git LFS: %s' % (unit_name(u), git_detail(r)))
    apply_permissions(ctx)
    say('Done: %s is free for others to edit.' % unit_name(u))
    return 0


# ----------------------------------------------------------------- hooks

def hook_pre_push(ctx, argv):
    """Refuse pushes that change a cell claimed by someone else on GitHub.
    Claim files themselves may always be pushed."""
    rem = argv[0] if argv else 'origin'
    try:
        lines = sys.stdin.buffer.read().decode('utf-8', 'replace').splitlines()
    except (OSError, ValueError):
        lines = []
    bad = {}
    for line in lines:
        f = line.split()
        if len(f) != 4 or f[1] == ZERO:
            continue
        local, remote_ref, base = f[1], f[2], f[3]
        if base == ZERO or ctx.git('cat-file', '-e', base + '^{commit}', check=False).rc != 0:
            tracking = 'refs/remotes/%s/%s' % (rem, remote_ref.split('refs/heads/', 1)[-1])
            if base != ZERO or ctx.git('rev-parse', '-q', '--verify', tracking,
                                       check=False).rc != 0:
                continue  # unknown remote state: GitHub rejects a non-fast-forward anyway
            base = ctx.git('merge-base', local, tracking).out.strip()
        if ctx.backend == 'lfs':
            claims = lfs_claims(ctx)
        else:
            claims = claims_tree(ctx, base)
        for p in changed_between(ctx, base, local):
            u = unit_of(p)
            c = claims.get(unit_path(u)) if u[0] == 'cell' else None
            if c and not is_mine(ctx, c):
                bad[unit_name(u)] = c
    if bad:
        say(HOOK_MARK)
        for name in sorted(bad):
            say('%s is being edited by %s. Only they can share changes to it.'
                % (name, who(bad[name])))
        say('Discard your changes to %s (forge sync discard), or ask them to click Done '
            'editing first.' % join_names(sorted(bad)))
        return 1
    return 0


def run_hook(name, argv):
    r = run_git(os.getcwd(), ['rev-parse', '--show-toplevel'], check=False)
    root = r.out.strip()
    if r.rc != 0 or not root or not os.path.isdir(os.path.join(root, 'analog')):
        return 0
    ctx = Ctx(root)
    if name == 'pre-push':
        return hook_pre_push(ctx, argv)
    if os.environ.get('FORGE_SYNC_ACTIVE') == '1':
        return 0  # forge applies permissions itself when it is done
    try:
        apply_permissions(ctx)
    except Stop:
        pass
    return 0


# ------------------------------------------------------------------ main

class Parser(argparse.ArgumentParser):
    def error(self, message):
        say('%s\nUsage: %s' % (message, self.format_usage().strip().replace('usage: ', '')))
        sys.exit(2)


def build_parsers():
    sync = Parser(prog='forge sync', description='Share and get design changes (Git).')
    ss = sync.add_subparsers(dest='sub')
    p = ss.add_parser('status', help='what changed, what is waiting')
    p.add_argument('--fetch', action='store_true')
    p.add_argument('--json', action='store_true')
    ss.add_parser('pull', help='get the latest changes')
    p = ss.add_parser('share', help='commit, get the latest and push')
    p.add_argument('-m', '--message', required=True)
    p.add_argument('--paths', nargs='+', metavar='P')
    p = ss.add_parser('discard', help='throw away unshared changes')
    p.add_argument('target', metavar='PATH|LIB/CELL')
    p.add_argument('--yes', action='store_true')
    p = ss.add_parser('resolve', help='pick a version for a conflicting cell')
    p.add_argument('target', metavar='LIB/CELL|PATH')
    p.add_argument('--mine', action='store_true')
    p.add_argument('--theirs', action='store_true')
    p = ss.add_parser('log', help='recent shared changes')
    p.add_argument('-n', type=int, default=20)
    p.add_argument('--json', action='store_true')
    p.add_argument('target', nargs='?', metavar='PATH|LIB/CELL')

    cell = Parser(prog='forge cell', description='Claim analog cells for editing.')
    cs = cell.add_subparsers(dest='sub')
    p = cs.add_parser('list', help='claimed cells')
    p.add_argument('--json', action='store_true')
    p.add_argument('--fetch', action='store_true')
    p = cs.add_parser('edit', help='claim a cell and make it writable')
    p.add_argument('target', metavar='LIB/CELL')
    p = cs.add_parser('done', help='release your claim')
    p.add_argument('target', metavar='LIB/CELL')
    p.add_argument('--share', action='store_true')
    p.add_argument('-m', '--message')
    p.add_argument('--discard', action='store_true')
    p = cs.add_parser('release', help="release someone else's stale claim")
    p.add_argument('target', metavar='LIB/CELL')
    p.add_argument('--force', action='store_true')
    p.add_argument('--reason')
    return {'sync': sync, 'cell': cell}


COMMANDS = {
    ('sync', 'status'): cmd_status, ('sync', 'pull'): cmd_pull, ('sync', 'share'): cmd_share,
    ('sync', 'discard'): cmd_discard, ('sync', 'resolve'): cmd_resolve, ('sync', 'log'): cmd_log,
    ('cell', 'list'): cmd_cell_list, ('cell', 'edit'): cmd_cell_edit,
    ('cell', 'done'): cmd_cell_done, ('cell', 'release'): cmd_cell_release,
}


def main(argv):
    if len(argv) >= 2 and argv[0] == 'hook':
        return run_hook(argv[1], argv[2:])
    parsers = build_parsers()
    if not argv or argv[0] not in parsers:
        say('Usage: gitsync.py sync|cell|hook ...')
        return 2
    group = argv[0]
    a = parsers[group].parse_args(argv[1:])
    if not a.sub:
        parsers[group].print_usage(sys.stderr)
        return 2
    ctx = Ctx(find_root(os.environ.get('FORGE_REPO', '')))
    check_backend(ctx)
    return COMMANDS[(group, a.sub)](ctx, a)


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except Stop as e:
        say(e.msg)
        sys.exit(e.code)
    except KeyboardInterrupt:
        sys.exit(1)
    except Exception as e:  # no stack traces for users; FORGE_DEBUG=1 shows one
        if os.environ.get('FORGE_DEBUG') == '1':
            raise
        say('Something went wrong in forge (%s: %s). Ask for help and mention this message.'
            % (type(e).__name__, e))
        sys.exit(1)
