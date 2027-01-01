#!/usr/bin/python3
# Forge Silicon Design Hub: one window to start the Cadence tools, browse project
# files, edit and share cells, and run the project's tasks, for people who
# would rather not use a terminal.
#
#   forge gui                      (or Activities > "Forge Silicon Design Hub")
#   python3 forge/gui/hub.py --selftest --shots DIR
#
# The Hub never runs Git or Cadence tools itself: every action is a "forge"
# command from docs/dev/interfaces.md. JSON queries run in background threads;
# actions run in the output panel at the bottom so their output streams live.
# Written for the system python3 (3.6) with GTK 3.22 and VTE 2.91 on Rocky 8.
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import threading
import time
import traceback

import gi
gi.require_version('Gtk', '3.0')
gi.require_version('Gdk', '3.0')
gi.require_version('Vte', '2.91')
gi.require_version('GdkPixbuf', '2.0')
from gi.repository import Gdk, GdkPixbuf, Gio, GLib, Gtk, Pango, Vte  # noqa: E402

APP_TITLE = 'Forge Silicon Design Hub'
HERE = os.path.dirname(os.path.abspath(__file__))
FORGE_HOME = os.path.dirname(HERE)
MASTER = os.path.dirname(FORGE_HOME)
ICON = os.path.join(FORGE_HOME, 'share', 'forge-silicon.svg')
SELFTEST = {'on': False, 'errors': []}
# Same rule as forge/libexec/new-project.sh (keep the two in step).
PROJECT_NAME_RE = re.compile(r'^[a-z][a-z0-9_-]{1,31}$')
PROJECT_NAME_HINT = ('2-32 lower-case letters, digits, "-" or "_", starting with a letter '
                     '(no capitals, dots or spaces)')

AREA_TITLES = {'analog': 'Analog', 'digital': 'Digital',
               'integration': 'Integration', 'any': 'General'}

CSS = b"""
.forge-badge { border-radius: 9px; padding: 0px 7px; font-size: smaller;
               color: #ffffff; background-color: #6b7280; }
.forge-badge.behind { background-color: #2563eb; }
.forge-badge.unshared { background-color: #b45309; }
.forge-badge.editing { background-color: #047857; }
.forge-badge.open { background-color: #7c3aed; }
.forge-badge.problem { background-color: #dc2626; }
.forge-tool { padding: 14px; }
.forge-tool-title { font-size: larger; font-weight: bold; }
.forge-muted { opacity: 0.72; }
.forge-heading { font-weight: bold; font-size: larger; }
.forge-panel-header { padding: 2px 6px; }
/* Header in the Forge NU palette (forgenu.com): plum bar, burnt-orange
   rule, cream text, orange accent; Jost where installed. */
headerbar.forge-header { background-image: none; background-color: #422133;
    color: #FAF9F4; border-bottom: 3px solid #BF5813; box-shadow: none; }
headerbar.forge-header:backdrop { background-color: #4d2a3d; }
headerbar.forge-header button { color: #FAF9F4; background-image: none;
    background-color: transparent; border-color: transparent; box-shadow: none;
    text-shadow: none; -gtk-icon-shadow: none; }
headerbar.forge-header button:hover { background-color: rgba(250, 249, 244, 0.16); }
.forge-brand { font-family: Jost, Cantarell, sans-serif; font-weight: 600;
    font-size: 13pt; color: #FAF9F4; }
.forge-brand-sub { color: rgba(250, 249, 244, 0.78); font-size: smaller; }
"""


# ----------------------------------------------------------------- forge calls

class Result(object):
    """What one forge command did."""

    def __init__(self, rc, out, err):
        self.rc, self.out, self.err = rc, out, err
        self.data = None
        self.bad_json = False

    @property
    def ok(self):
        return self.rc == 0 and not self.bad_json

    @property
    def unavailable(self):
        """The command does not exist in this Forge version (yet)."""
        e = self.err.lower()
        return self.rc in (2, 127) and ('unknown command' in e or 'usage' in e or
                                        'not found' in e) or self.bad_json

    def message(self):
        if self.unavailable:
            return 'This feature is not available yet in your Forge tools.'
        text = self.err.strip() or self.out.strip()
        return text or 'The command failed (exit %d).' % self.rc


class Forge(object):
    """Runs the forge dispatcher of this checkout (or FORGE_HUB_FORGE)."""

    def __init__(self):
        self.path = os.environ.get('FORGE_HUB_FORGE') or \
            os.path.join(FORGE_HOME, 'bin', 'forge')
        self.env = dict(os.environ)
        # Never let Git stop and wait for a password nobody can type.
        self.env['GIT_TERMINAL_PROMPT'] = '0'
        self.env.setdefault('GIT_SSH_COMMAND', 'ssh -o BatchMode=yes')
        self.env['FORGE_HUB'] = '1'

    def argv(self, args, repo=None):
        cmd = [self.path] if os.access(self.path, os.X_OK) else ['/bin/bash', self.path]
        if repo:
            cmd += ['--repo', repo]
        return cmd + list(args)

    def run(self, args, repo=None, timeout=180):
        try:
            p = subprocess.run(self.argv(args, repo), stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               universal_newlines=True, timeout=timeout,
                               env=self.env, cwd=os.path.expanduser('~'))
            return Result(p.returncode, p.stdout, p.stderr)
        except subprocess.TimeoutExpired:
            return Result(124, '', 'The command took too long (over %d s).' % timeout)
        except OSError as e:
            return Result(127, '', 'Could not run forge: %s' % e)

    def json(self, args, repo=None, timeout=180):
        r = self.run(list(args) + ['--json'], repo, timeout)
        if r.rc == 0:
            try:
                r.data = json.loads(r.out)
            except ValueError:
                r.bad_json = True
        return r


def in_background(work, done):
    """Run work() in a thread, then done(result) in the GTK main loop."""
    def target():
        try:
            result = work()
        except Exception as e:  # report it in the UI, never kill the thread silently
            traceback.print_exc()
            result = Result(1, '', 'Internal error: %s' % e)
        GLib.idle_add(_call_once, done, result)
    t = threading.Thread(target=target)
    t.daemon = True
    t.start()


def _call_once(fn, arg):
    try:
        fn(arg)
    except Exception:
        traceback.print_exc()
        SELFTEST['errors'].append(traceback.format_exc())
    return False


def ago(epoch):
    if not epoch:
        return ''
    s = max(0, int(time.time() - float(epoch)))
    if s < 90:
        return 'just now'
    for size, unit in ((86400, 'day'), (3600, 'hour'), (60, 'minute')):
        if s >= size:
            n = s // size
            return '%d %s%s ago' % (n, unit, '' if n == 1 else 's')
    return ''


def when(epoch):
    try:
        return time.strftime('%b %d %H:%M', time.localtime(float(epoch)))
    except (TypeError, ValueError):
        return ''


def open_with(argv):
    try:
        subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
        return True
    except OSError:
        return False


def open_file(path):
    """Text files in gedit, folders in the file browser, the rest by type."""
    if os.path.isdir(path):
        return open_with(['nautilus', '--new-window', path]) or open_with(['xdg-open', path])
    ctype, _ = Gio.content_type_guess(path, None)
    text_ext = ('.v', '.sv', '.vh', '.svh', '.f', '.tcl', '.sdc', '.scs', '.il',
                '.md', '.txt', '.conf', '.sh', '.py', '.lib', '.lef', '.log', '.cdl',
                '.sp', '.spi', '.json', '.tsv', '.csv')
    if path.endswith(text_ext) or Gio.content_type_is_a(ctype, 'text/plain'):
        return open_with(['gedit', path]) or open_with(['xdg-open', path])
    return open_with(['xdg-open', path])


def label(text, cls=None, xalign=0.0, wrap=False, markup=False, selectable=False):
    lb = Gtk.Label()
    if markup:
        lb.set_markup(text)
    else:
        lb.set_text(text)
    lb.set_xalign(xalign)
    if wrap:
        lb.set_line_wrap(True)
        lb.set_line_wrap_mode(Pango.WrapMode.WORD_CHAR)
    if cls:
        for c in cls.split():
            lb.get_style_context().add_class(c)
    lb.set_selectable(selectable)
    return lb


def button(text, tip, handler, icon=None, suggested=False, destructive=False):
    b = Gtk.Button()
    if icon:
        box = Gtk.Box(spacing=6)
        box.pack_start(Gtk.Image.new_from_icon_name(icon, Gtk.IconSize.BUTTON), False, False, 0)
        box.pack_start(Gtk.Label(label=text), False, False, 0)
        b.add(box)
    else:
        b.set_label(text)
    b.set_tooltip_text(tip)
    if not text:
        # Icon-only: screen readers read this name instead of nothing.
        b.get_accessible().set_name(tip.split('. ')[0].split(' (')[0])
    if suggested:
        b.get_style_context().add_class('suggested-action')
    if destructive:
        b.get_style_context().add_class('destructive-action')
    if handler:
        b.connect('clicked', lambda *_: handler())
    return b


def scrolled(child, min_h=0):
    sw = Gtk.ScrolledWindow()
    sw.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC)
    if min_h:
        sw.set_min_content_height(min_h)
    sw.add(child)
    return sw


def badge(text, kind):
    lb = label(text, 'forge-badge ' + kind)
    lb.set_halign(Gtk.Align.START)
    return lb


def clear(container):
    for c in container.get_children():
        container.remove(c)
        c.destroy()


def cell_target(change):
    """The name forge expects for a change: lib/cell for cells, else the path."""
    if change.get('kind') == 'cell' and change.get('lib') and change.get('cell'):
        return '%s/%s' % (change['lib'], change['cell'])
    return change.get('path', '')


def may_conflict(args):
    """Commands that pull, so exit 1 may mean "conflicts wait for a choice"."""
    a = list(args)
    return a[:2] in (['sync', 'pull'], ['sync', 'share'], ['sync', 'resolve'],
                     ['cell', 'edit'], ['cell', 'done'])


def conflict_words(c):
    return ('cell %s/%s' % (c.get('lib'), c.get('cell')) if c.get('kind') == 'cell'
            else c.get('path', '?'))


# ------------------------------------------------------------- output panel

class RunPanel(Gtk.Box):
    """Bottom panel: one VTE terminal where actions run, plus an optional
    interactive shell in the project's workspace."""

    def __init__(self, hub):
        Gtk.Box.__init__(self, orientation=Gtk.Orientation.VERTICAL)
        self.hub = hub
        self.child_pid = None
        self.on_done = None
        self.err_file = None
        self.shell_pid = None
        self.shell_dir = None
        self.running_title = ''

        head = Gtk.Box(spacing=6)
        head.get_style_context().add_class('forge-panel-header')
        self.title = label('Output', 'forge-heading')
        self.spinner = Gtk.Spinner()
        self.status = label('Nothing running. Tasks and actions show their progress here.',
                            'forge-muted')
        self.status.set_ellipsize(Pango.EllipsizeMode.END)
        self.stop_btn = button('Stop', 'Stop the command that is running now', self.stop,
                               icon='process-stop')
        self.stop_btn.set_sensitive(False)
        self.clear_btn = button('Clear', 'Clear the output shown below', self.clear,
                                icon='edit-clear')
        self.shell_btn = Gtk.ToggleButton(label='Show terminal')
        self.shell_btn.set_tooltip_text(
            'Switch to a command line in this project\'s workspace, for the commands in the '
            'documentation. Switch back to see task output.')
        self.shell_btn.connect('toggled', self.on_shell_toggled)
        head.pack_start(self.title, False, False, 0)
        head.pack_start(self.spinner, False, False, 0)
        head.pack_start(self.status, True, True, 0)
        for w in (self.shell_btn, self.clear_btn, self.stop_btn):
            head.pack_end(w, False, False, 0)
        self.pack_start(head, False, False, 2)

        self.out = self._terminal()
        self.out.connect('child-exited', self.on_child_exited)
        self.shell = self._terminal()
        self.shell.connect('child-exited', self.on_shell_exited)
        self.stack = Gtk.Stack()
        self.stack.add_named(self._wrap(self.out), 'out')
        self.stack.add_named(self._wrap(self.shell), 'shell')
        self.pack_start(self.stack, True, True, 0)

    @staticmethod
    def _terminal():
        t = Vte.Terminal()
        t.set_scrollback_lines(20000)
        t.set_font(Pango.FontDescription('Monospace 10'))
        t.set_size_request(-1, 80)
        return t

    @staticmethod
    def _wrap(term):
        box = Gtk.Box()
        sb = Gtk.Scrollbar(orientation=Gtk.Orientation.VERTICAL,
                           adjustment=term.get_vadjustment())
        box.pack_start(term, True, True, 0)
        box.pack_start(sb, False, False, 0)
        return box

    def busy(self):
        return self.child_pid is not None

    def _spawn(self, term, argv, cwd, env):
        envv = ['%s=%s' % kv for kv in env.items()]
        try:
            ok, pid = term.spawn_sync(Vte.PtyFlags.DEFAULT, cwd, argv, envv,
                                      GLib.SpawnFlags.DO_NOT_REAP_CHILD, None, None, None)
        except GLib.Error as e:
            term.feed(('\r\nCould not start: %s\r\n' % e.message).encode())
            return None
        return pid if ok else None

    def run(self, argv, title, cwd=None, on_done=None):
        """Run argv in the output terminal; on_done(rc, stderr_text) afterwards."""
        if self.busy():
            self.hub.info('Please wait', 'Another task is still running in the panel at the '
                          'bottom. Wait for it to finish, or press Stop.')
            return False
        if self.shell_btn.get_active():
            self.shell_btn.set_active(False)
        fd, self.err_file = tempfile.mkstemp(prefix='forge-hub-', suffix='.err')
        os.close(fd)
        script = ('printf "\\n\\033[1m> %s\\033[0m\\n" "$FORGE_HUB_TITLE"; '
                  '{ "$@" 2>&1 1>&3 | tee "$FORGE_HUB_ERR"; } 3>&1; rc=${PIPESTATUS[0]}; '
                  'if [ "$rc" = 0 ]; then printf "\\033[32mFinished.\\033[0m\\n"; '
                  'else printf "\\033[31mDid not finish (code %s): the lines above say why.\\033[0m\\n" "$rc"; fi; '
                  'exit "$rc"')
        env = dict(self.hub.forge.env)
        env['FORGE_HUB_TITLE'] = title
        env['FORGE_HUB_ERR'] = self.err_file
        cwd = cwd if cwd and os.path.isdir(cwd) else os.path.expanduser('~')
        pid = self._spawn(self.out, ['/bin/bash', '-c', script, 'forge-hub'] + list(argv),
                          cwd, env)
        if pid is None:
            return False
        self.child_pid = pid
        self.running_title = title
        self.on_done = on_done
        self.spinner.start()
        self.status.set_text('Running: %s' % title)
        self.stop_btn.set_sensitive(True)
        return True

    def on_child_exited(self, term, status):
        if os.WIFEXITED(status):
            rc = os.WEXITSTATUS(status)
        elif os.WIFSIGNALED(status):
            rc = 128 + os.WTERMSIG(status)
        else:
            rc = status
        err = ''
        if self.err_file:
            try:
                with open(self.err_file, errors='replace') as f:
                    err = f.read()
                os.unlink(self.err_file)
            except OSError:
                pass
            self.err_file = None
        self.child_pid = None
        self.spinner.stop()
        self.stop_btn.set_sensitive(False)
        self.status.set_text('Last task finished.' if rc == 0 else
                             'Last task did not finish (code %d); see below.' % rc)
        done, self.on_done = self.on_done, None
        if done:
            done(rc, err)

    def stop(self):
        if self.child_pid and self.hub.confirm(
                'Stop the running task?', 'The task is stopped where it is. Anything it was '
                'writing may be left half done.', 'Stop it'):
            try:
                os.killpg(self.child_pid, 15)
            except OSError:
                pass

    def clear(self):
        self.out.reset(True, True)
        if self.stack.get_visible_child_name() == 'shell':
            self.shell.reset(True, True)

    def on_shell_toggled(self, btn):
        if not btn.get_active():
            self.stack.set_visible_child_name('out')
            self.title.set_text('Output')
            btn.set_label('Show terminal')
            self.status.set_text('Running: %s' % self.running_title if self.busy() else
                                 'Tasks and actions show their progress here.')
            return
        btn.set_label('Show task output')
        self.stack.set_visible_child_name('shell')
        self.title.set_text('Terminal')
        p = self.hub.project
        want = (p and p.get('workspace') if p and os.path.isdir(p.get('workspace') or '')
                else p and p.get('checkout')) or os.path.expanduser('~')
        if self.shell_pid is None or self.shell_dir != want:
            if self.shell_pid:
                try:
                    os.killpg(self.shell_pid, 1)
                except OSError:
                    pass
                self.shell.feed(b'\r\n')
            env = dict(self.hub.forge.env)
            env.pop('GIT_SSH_COMMAND', None)
            env.pop('GIT_TERMINAL_PROMPT', None)
            env['PATH'] = os.path.dirname(self.hub.forge.path) + ':' + env.get('PATH', '')
            self.shell.feed(('Terminal in %s. Type "forge help" for the commands.\r\n'
                             % want).encode())
            self.shell_pid = self._spawn(self.shell, ['/bin/bash', '-i'], want, env)
            self.shell_dir = want
        self.status.set_text('Terminal in %s' % want)
        self.shell.grab_focus()

    def on_shell_exited(self, term, status):
        self.shell_pid = None
        self.shell_dir = None
        if self.shell_btn.get_active():
            self.shell_btn.set_active(False)


# -------------------------------------------------------------------- pages

class Page(Gtk.Box):
    """One tab. set_project() is called when the selection changes."""
    title = ''

    def __init__(self, hub):
        Gtk.Box.__init__(self, orientation=Gtk.Orientation.VERTICAL, spacing=10)
        self.set_border_width(14)
        self.hub = hub
        self.forge = hub.forge
        self.project = None

    def set_project(self, p):
        self.project = p
        self.refresh()

    def refresh(self):
        pass

    @property
    def repo(self):
        return self.project and self.project.get('checkout')

    def query(self, args, done, timeout=120):
        """Run a JSON query for this page's project in the background; drop
        the answer if the user switched project meanwhile."""
        p = self.project
        repo = self.repo

        def finish(r):
            if p is self.project:
                done(r)
        in_background(lambda: self.forge.json(args, repo, timeout), finish)

    def act(self, args, title, refresh=True, then=None, cwd=None):
        """Run a forge action for this project in the output panel."""
        repo = self.repo

        def done(rc, err):
            if rc == 1 and may_conflict(args):
                # A pull that hit a conflict: ask about each conflicting cell or
                # file (the error text is shown only if there is none).
                self.hub.check_conflicts(repo, title, rc, err)
            else:
                self.hub.report(title, rc, err)
            if refresh:
                self.hub.refresh_current()
            if then:
                then(rc)
        return self.hub.panel.run(self.forge.argv(args, self.repo), title,
                                  cwd or self.repo, done)


class LaunchPage(Page):
    title = 'Launch'

    def __init__(self, hub):
        Page.__init__(self, hub)
        self.pack_start(label('Start a design tool', 'forge-heading'), False, False, 0)
        self.pack_start(label('Each tool opens in its own window, in your private workspace '
                              'for this project. Big tools can take a minute to appear.',
                              'forge-muted', wrap=True), False, False, 0)
        self.tools = Gtk.Grid(column_spacing=10, row_spacing=10, column_homogeneous=True)
        self.pack_start(self.tools, False, False, 0)
        self.starting = label('', 'forge-muted')
        self.pack_start(self.starting, False, False, 0)

        row = Gtk.Box(spacing=8)
        row.pack_start(label('Tools you have open', 'forge-heading'), False, False, 0)
        row.pack_end(button('Refresh', 'Check again which tools are running', self.load_running,
                            icon='view-refresh'), False, False, 0)
        self.pack_start(row, False, False, 4)
        self.running = Gtk.ListBox()
        self.running.set_selection_mode(Gtk.SelectionMode.NONE)
        self.pack_start(scrolled(self.running, 110), True, True, 0)

        row = Gtk.Box(spacing=8)
        row.pack_start(button('Open project folder', 'Show the project\'s shared files (the '
                              'Git checkout) in the file browser', self.open_checkout,
                              icon='folder'), False, False, 0)
        row.pack_start(button('Open my workspace', 'Show your private workspace for this '
                              'project: tool runs, logs and scratch libraries',
                              self.open_workspace, icon='folder-open'), False, False, 0)
        self.pack_end(row, False, False, 0)

    def refresh(self):
        clear(self.tools)
        clear(self.running)
        if not self.project:
            self.tools.attach(label('Choose a project on the left, or press "Join a '
                                    'project..." to get one.', wrap=True), 0, 0, 1, 1)
            self.tools.show_all()
            return
        self.tools.attach(label('Loading the tools...', 'forge-muted'), 0, 0, 1, 1)
        self.tools.show_all()
        self.query(['tools'], self.show_tools)
        self.load_running()

    def show_tools(self, r):
        clear(self.tools)
        if not r.ok:
            self.tools.attach(label('Could not list the tools: %s' % r.message(), wrap=True),
                              0, 0, 1, 1)
            self.tools.show_all()
            return
        for n, t in enumerate(r.data):
            b = Gtk.Button()
            b.get_style_context().add_class('forge-tool')
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
            box.pack_start(label(t.get('title', t['id']), 'forge-tool-title'), False, False, 0)
            box.pack_start(label(t.get('description', ''), 'forge-muted', wrap=True),
                           False, False, 0)
            area = AREA_TITLES.get(t.get('area'), '')
            if not t.get('available', True):
                box.pack_start(label('Not available: %s' % (t.get('reason') or 'unknown reason'),
                                     wrap=True), False, False, 0)
                b.set_sensitive(False)
            b.add(box)
            b.set_tooltip_text('Start %s for this project%s.' % (
                t.get('title', t['id']), ' (%s design)' % area.lower() if area and
                t.get('area') != 'any' else ''))
            b.connect('clicked', lambda _b, tool=t: self.launch(tool))
            b.set_hexpand(True)
            self.tools.attach(b, n % 3, n // 3, 1, 1)
        if not r.data:
            self.tools.attach(label('This project has no tools to start.', 'forge-muted'),
                              0, 0, 1, 1)
        self.tools.show_all()

    def launch(self, tool, extra=None):
        name = tool.get('title', tool['id'])
        args = ['launch', '--detach', tool['id']] + list(extra or tool.get('args') or [])
        self.starting.set_text('Starting %s... (it can take a minute; a failed start is '
                               'reported here)' % name)
        repo = self.repo

        def done(r):
            self.starting.set_text('')
            if r.rc != 0:
                self.hub.report('Start %s' % name, r.rc, r.message())
            else:
                self.starting.set_text('%s is starting. Its window opens shortly.' % name)
                self.started_tool = tool['id']
                # Re-check soon: the tool appears under "Tools you have open"
                # (or the line is cleared if it never does).
                GLib.timeout_add_seconds(20, lambda: self.load_running() and False)
                GLib.timeout_add_seconds(60, lambda: self.clear_starting(tool['id']))
            self.load_running()
        in_background(lambda: self.forge.run(args, repo, timeout=120), done)

    def clear_starting(self, tool_id=None):
        if tool_id is None or getattr(self, 'started_tool', None) == tool_id:
            self.starting.set_text('')
            self.started_tool = None
        return False

    def load_running(self):
        if self.project:
            self.query(['running'], self.show_running)

    def show_running(self, r):
        clear(self.running)
        rows = r.data if r.ok else []
        if not r.ok:
            self.running.add(label('  ' + r.message(), 'forge-muted'))
        elif not rows:
            self.running.add(label('  None. Tools you start from here are listed here.',
                                   'forge-muted'))
        for t in rows:
            box = Gtk.Box(spacing=8)
            box.set_border_width(4)
            box.pack_start(label('%s' % t.get('tool'), 'forge-tool-title'), False, False, 0)
            box.pack_start(label('started %s' % ago(t.get('started')), 'forge-muted'),
                           False, False, 0)
            box.pack_end(button('Stop', 'Close this tool. Save your work in it first.',
                                lambda t=t: self.stop(t), icon='process-stop',
                                destructive=True), False, False, 0)
            box.pack_end(button('View log', 'Open the messages this tool printed',
                                lambda t=t: open_file(t.get('log', '')), icon='text-x-generic'),
                         False, False, 0)
            self.running.add(box)
        self.running.show_all()
        if any(t.get('tool') == getattr(self, 'started_tool', None) for t in rows):
            self.clear_starting()
        self.hub.update_badges(self.project, running=rows)

    def stop(self, t):
        if not self.hub.confirm('Stop %s?' % t.get('tool'),
                                'Save your work in %s first: stopping it closes the window '
                                'and unsaved changes are lost.' % t.get('tool'), 'Stop it'):
            return
        repo = self.repo
        in_background(lambda: self.forge.run(['stop', str(t.get('pid'))], repo, timeout=60),
                      lambda r: (self.hub.report('Stop %s' % t.get('tool'), r.rc, r.message())
                                 if r.rc else None, self.load_running()))

    def open_checkout(self):
        if self.repo:
            open_file(self.repo)

    def open_workspace(self):
        ws = self.project and self.project.get('workspace')
        if ws and os.path.isdir(ws):
            open_file(ws)
        else:
            self.hub.info('No workspace yet', 'This project has no workspace yet. Open '
                          '"Help & settings" and choose "Run setup again".')


class FilesPage(Page):
    title = 'Files'
    COLS = (str, str, str, str, str, str)  # icon, name, path, kind, lib, cell

    def __init__(self, hub):
        Page.__init__(self, hub)
        self.store = Gtk.TreeStore(*self.COLS)
        self.view = Gtk.TreeView(model=self.store)
        self.view.set_headers_visible(False)
        col = Gtk.TreeViewColumn('Name')
        icon = Gtk.CellRendererPixbuf()
        text = Gtk.CellRendererText()
        col.pack_start(icon, False)
        col.pack_start(text, True)
        col.add_attribute(icon, 'icon-name', 0)
        col.add_attribute(text, 'markup', 1)
        self.view.append_column(col)
        self.view.connect('row-activated', lambda *_: self.open_selected())
        self.view.get_selection().connect('changed', lambda *_: self.update_buttons())

        bar = Gtk.Box(spacing=6)
        self.b_open = button('Open', 'Open the file in the text editor, or the folder in the '
                             'file browser (double-click does the same)', self.open_selected,
                             icon='document-open')
        self.b_folder = button('Show in folder', 'Open the folder that holds this item in '
                               'the file browser', self.open_folder, icon='folder')
        self.b_virt = button('Open in Virtuoso', 'Open this cell in Virtuoso (read-only '
                             'unless you are editing it; see the Cells tab)', self.open_virtuoso,
                             icon='applications-engineering')
        self.b_hist = button('History', 'Who changed this and when', self.history,
                             icon='document-open-recent')
        for b in (self.b_open, self.b_folder, self.b_virt, self.b_hist):
            bar.pack_start(b, False, False, 0)
        bar.pack_end(button('Refresh', 'Read the folders again', self.refresh,
                            icon='view-refresh'), False, False, 0)
        self.pack_start(bar, False, False, 0)
        self.pack_start(scrolled(self.view), True, True, 0)
        self.update_buttons()

    def refresh(self):
        self.store.clear()
        if not self.project:
            return
        p = self.project
        forge = self.forge

        def work():
            cells = {}
            if 'analog' in (p.get('areas') or []):
                r = forge.json(['cell', 'list'], p.get('checkout'), timeout=60)
                for c in (r.data if r.ok else []):
                    cells['%s/%s' % (c.get('lib'), c.get('cell'))] = c
            return self.scan(p, cells)
        in_background(work, lambda tree: self.fill(p, tree))

    @staticmethod
    def scan(p, claims):
        """Read the checkout in a thread; return [(parent_index, row)]."""
        rows = []
        repo = p.get('checkout') or ''
        budget = [4000]

        def add(parent, icon, name, path, kind, lib='', cell=''):
            rows.append((parent, [icon, name, path, kind, lib, cell]))
            budget[0] -= 1
            return len(rows) - 1

        def esc(s):
            return GLib.markup_escape_text(s)

        def walk(parent, d, depth):
            try:
                names = sorted(os.listdir(d), key=lambda n: (not os.path.isdir(
                    os.path.join(d, n)), n.lower()))
            except OSError:
                return
            for n in names:
                if n.startswith('.') or budget[0] <= 0:
                    continue
                path = os.path.join(d, n)
                if os.path.isdir(path):
                    i = add(parent, 'folder', esc(n), path, 'dir')
                    if depth < 6:
                        walk(i, path, depth + 1)
                else:
                    add(parent, 'text-x-generic', esc(n), path, 'file')

        if not os.path.isdir(repo):
            add(-1, 'dialog-warning', 'The project folder is missing: %s' % esc(repo), '', 'none')
            return rows
        libs = os.path.join(repo, 'analog', 'libs')
        if os.path.isdir(os.path.join(repo, 'analog')):
            top = add(-1, 'applications-engineering', '<b>Analog libraries</b>',
                      os.path.join(repo, 'analog'), 'dir')
            for lib in sorted(os.listdir(libs)) if os.path.isdir(libs) else []:
                lp = os.path.join(libs, lib)
                if lib.startswith('.') or not os.path.isdir(lp):
                    continue
                li = add(top, 'folder', esc(lib), lp, 'lib', lib)
                for cell in sorted(os.listdir(lp)):
                    cp = os.path.join(lp, cell)
                    if cell.startswith('.') or not os.path.isdir(cp):
                        continue
                    c = claims.get('%s/%s' % (lib, cell))
                    note = ''
                    if c:
                        note = (' <span foreground="#047857">(you are editing)</span>'
                                if c.get('mine') else
                                ' <span foreground="#b45309">(being edited by %s)</span>'
                                % esc(c.get('name') or c.get('holder') or 'someone'))
                    ci = add(li, 'x-office-drawing', esc(cell) + note, cp, 'cell', lib, cell)
                    for view in sorted(os.listdir(cp)):
                        vp = os.path.join(cp, view)
                        if os.path.isdir(vp) and not view.startswith('.'):
                            add(ci, 'image-x-generic', esc(view), vp, 'view', lib, cell)
            other = [n for n in sorted(os.listdir(os.path.join(repo, 'analog')))
                     # claims/ is Forge's bookkeeping; the Cells tab shows it.
                     if n not in ('libs', 'claims') and not n.startswith('.')]
            for n in other:
                path = os.path.join(repo, 'analog', n)
                if os.path.isdir(path):
                    walk(add(top, 'folder', esc(n), path, 'dir'), path, 1)
                else:
                    add(top, 'text-x-generic', esc(n), path, 'file')
        if os.path.isdir(os.path.join(repo, 'digital')):
            top = add(-1, 'utilities-terminal', '<b>Digital blocks</b>',
                      os.path.join(repo, 'digital'), 'dir')
            walk(top, os.path.join(repo, 'digital'), 1)
        if os.path.isdir(os.path.join(repo, 'integration')):
            top = add(-1, 'network-workgroup', '<b>Integration benches</b>',
                      os.path.join(repo, 'integration'), 'dir')
            walk(top, os.path.join(repo, 'integration'), 1)
        top = add(-1, 'folder', '<b>Other project files</b>', repo, 'dir')
        for n in sorted(os.listdir(repo)):
            if n.startswith('.') or n in ('analog', 'digital', 'integration'):
                continue
            path = os.path.join(repo, n)
            if os.path.isdir(path):
                walk(add(top, 'folder', esc(n), path, 'dir'), path, 1)
            else:
                add(top, 'text-x-generic', esc(n), path, 'file')
        ws = p.get('workspace') or ''
        if os.path.isdir(ws):
            top = add(-1, 'folder-open', '<b>My workspace</b> <small>(private: runs, logs, '
                      'scratch libraries)</small>', ws, 'dir')
            for n in sorted(os.listdir(ws)):
                if n.startswith('.'):
                    continue
                path = os.path.join(ws, n)
                if os.path.isdir(path):
                    walk(add(top, 'folder', esc(n), path, 'dir'), path, 2)
                else:
                    add(top, 'text-x-generic', esc(n), path, 'file')
        return rows

    def fill(self, p, rows):
        if p is not self.project or isinstance(rows, Result):
            return
        self.store.clear()
        iters = []
        for parent, row in rows:
            iters.append(self.store.append(iters[parent] if parent >= 0 else None, row))
        # Expand the top-level sections only.
        it = self.store.get_iter_first()
        while it:
            self.view.expand_row(self.store.get_path(it), False)
            it = self.store.iter_next(it)
        self.update_buttons()

    def selected(self):
        model, it = self.view.get_selection().get_selected()
        if it is None:
            return None
        return dict(zip(('icon', 'name', 'path', 'kind', 'lib', 'cell'), model[it][:]))

    def update_buttons(self):
        s = self.selected()
        kind = s and s['kind']
        self.b_open.set_sensitive(bool(s and s['path']))
        self.b_folder.set_sensitive(bool(s and s['path']))
        self.b_virt.set_sensitive(kind in ('cell', 'view'))
        self.b_hist.set_sensitive(bool(s and s['path']))

    def open_selected(self):
        s = self.selected()
        if not s or not s['path']:
            return
        if s['kind'] in ('cell', 'view'):
            self.open_virtuoso()
        else:
            open_file(s['path'])

    def open_folder(self):
        s = self.selected()
        if s and s['path']:
            open_file(s['path'] if s['kind'] == 'dir' else os.path.dirname(s['path']))

    def open_virtuoso(self):
        s = self.selected()
        if not s or s['kind'] not in ('cell', 'view'):
            return
        view = os.path.basename(s['path']) if s['kind'] == 'view' else 'schematic'
        st = self.hub.state.get(self.repo, {})
        if any(t.get('tool') == 'virtuoso' for t in st.get('running') or []):
            self.hub.info('Virtuoso is already open',
                          'Virtuoso is already running for this project. In its Library '
                          'Manager, open library "%s", cell "%s", view "%s".'
                          % (s['lib'], s['cell'], view))
            return
        ws = self.project.get('workspace') or ''
        if not os.path.isdir(ws):
            self.hub.info('No workspace yet', 'Run setup first (Help & settings).')
            return
        mine = any(c.get('mine') and c.get('lib') == s['lib'] and c.get('cell') == s['cell']
                   for c in st.get('cells') or [])
        run = os.path.join(ws, '.forge')
        try:
            os.makedirs(run, exist_ok=True)
            replay = os.path.join(run, 'hub-open.il')
            with open(replay, 'w') as f:
                f.write('; written by the Design Hub to open one cellview at start-up\n'
                        'ddsOpenLibManager()\n'
                        'deOpenCellView("%s" "%s" "%s" "" nil "%s")\n'
                        % (s['lib'], s['cell'], view, 'a' if mine else 'r'))
        except OSError as e:
            self.hub.info('Could not open the cell', str(e))
            return
        tool = {'id': 'virtuoso', 'title': 'Virtuoso'}
        self.hub.launch_page.launch(tool, ['-replay', replay])
        self.hub.show_page(self.hub.launch_page)

    def history(self):
        s = self.selected()
        if not s:
            return
        target = '%s/%s' % (s['lib'], s['cell']) if s['kind'] in ('cell', 'view') else \
            os.path.relpath(s['path'], self.repo) if s['path'].startswith(self.repo + '/') \
            else s['path']
        self.hub.show_history(self.project, target)


class CellsPage(Page):
    title = 'Cells'

    def __init__(self, hub):
        Page.__init__(self, hub)
        self.pack_start(label('Who is editing which analog cell', 'forge-heading'),
                        False, False, 0)
        self.pack_start(label(
            'Only one person edits a cell at a time. Cells you have not claimed open '
            'read-only in Virtuoso. Choose "Edit a cell" before you change one, and '
            '"Done editing" when your changes are shared.', 'forge-muted', wrap=True),
            False, False, 0)
        self.store = Gtk.ListStore(str, str, str, str, bool, str)  # lib cell who since mine name
        self.view = Gtk.TreeView(model=self.store)
        for i, t in enumerate(('Library', 'Cell', 'Being edited by', 'Since')):
            r = Gtk.CellRendererText()
            c = Gtk.TreeViewColumn(t, r, text=i)
            c.set_resizable(True)
            c.set_expand(i == 2)
            self.view.append_column(c)
        self.view.get_selection().connect('changed', lambda *_: self.update_buttons())
        self.pack_start(scrolled(self.view, 160), True, True, 0)
        self.empty = label('', 'forge-muted')
        self.pack_start(self.empty, False, False, 0)
        bar = Gtk.Box(spacing=6)
        self.b_edit = button('Edit a cell...', 'Claim a cell so that you can change it. '
                             'Your teammates see that you are editing it.', self.edit,
                             icon='document-edit', suggested=True)
        self.b_done = button('Done editing', 'Share your changes to the selected cell (if '
                             'any) and let others edit it again', self.done,
                             icon='emblem-ok')
        self.b_release = button('Release stale claim...', 'Free a cell someone else claimed '
                                'and forgot (for example they left the team). Ask them '
                                'first.', self.release, icon='edit-delete', destructive=True)
        for b in (self.b_edit, self.b_done, self.b_release):
            bar.pack_start(b, False, False, 0)
        bar.pack_end(button('Refresh', 'Read the claims again', self.refresh,
                            icon='view-refresh'), False, False, 0)
        self.pack_start(bar, False, False, 0)
        self.update_buttons()

    def refresh(self):
        self.store.clear()
        if not self.project:
            return
        if 'analog' not in (self.project.get('areas') or []):
            self.empty.set_text('This project has no analog part, so there are no cells.')
            self.b_edit.set_sensitive(False)
            return
        self.b_edit.set_sensitive(True)
        self.empty.set_text('Loading...')
        self.query(['cell', 'list'], self.show)

    def show(self, r):
        self.store.clear()
        if not r.ok:
            self.empty.set_text(r.message())
            return
        for c in r.data:
            who = 'you' if c.get('mine') else (c.get('name') or c.get('holder') or '?')
            self.store.append([c.get('lib', ''), c.get('cell', ''), who,
                               ago(c.get('since')), bool(c.get('mine')),
                               c.get('holder') or ''])
        self.empty.set_text('' if r.data else 'Nobody is editing a cell right now.')
        self.hub.update_badges(self.project, cells=r.data)
        self.update_buttons()

    def selected(self):
        model, it = self.view.get_selection().get_selected()
        return None if it is None else model[it][:]

    def update_buttons(self):
        s = self.selected()
        self.b_done.set_sensitive(bool(s and s[4]))
        self.b_release.set_sensitive(bool(s and not s[4]))

    def edit(self):
        p = self.project
        dlg = self.hub.make_cell_picker(p)

        def picked(target):
            if target:
                self.act(['cell', 'edit', target], 'Edit cell %s' % target)
        dlg.connect('response', lambda d, resp: (picked(d.get_target() if
                                                        resp == Gtk.ResponseType.OK else None),
                                                 d.destroy()))
        dlg.show_all()

    def done(self):
        s = self.selected()
        if not s:
            return
        target = '%s/%s' % (s[0], s[1])
        dlg = Gtk.MessageDialog(transient_for=self.hub, modal=True,
                                message_type=Gtk.MessageType.QUESTION,
                                buttons=Gtk.ButtonsType.NONE,
                                text='Done editing %s?' % target)
        dlg.format_secondary_text(
            'If you changed the cell, describe the change so it is shared with the team. '
            'Leave it empty if you made no changes.')
        entry = Gtk.Entry()
        entry.set_placeholder_text('What did you change? (e.g. "Sized the input pair")')
        entry.set_activates_default(True)
        dlg.get_message_area().pack_start(entry, False, False, 0)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        dlg.add_button('Done editing', Gtk.ResponseType.OK)
        dlg.set_default_response(Gtk.ResponseType.OK)
        dlg.show_all()
        resp = dlg.run()
        msg = entry.get_text().strip()
        dlg.destroy()
        if resp != Gtk.ResponseType.OK:
            return
        changed = {'%s/%s' % (c.get('lib'), c.get('cell'))
                   for c in (self.hub.sync_page.status or {}).get('changes') or []
                   if c.get('kind') == 'cell'}
        if not msg and target in changed:
            # Done without a note does not share, and forge refuses to
            # release a changed cell: ask for the note instead.
            self.hub.info('Describe your change', 'You changed %s since it was last shared. '
                          'Choose Done editing again and write what you changed, so it is '
                          'shared with your team; or throw the change away on the Sync tab.'
                          % target)
            return
        args = ['cell', 'done', target]
        if msg:
            args += ['--share', '-m', msg]
        self.act(args, 'Done editing %s' % target)

    def release(self):
        s = self.selected()
        if not s:
            return
        target = '%s/%s' % (s[0], s[1])
        reason = self.hub.ask_text(
            'Release %s?' % target,
            '%s is being edited by %s. Releasing it lets someone else edit it, and %s may '
            'lose unshared work. Only do this when they forgot to release it; ask them '
            'first. Why are you releasing it?' % (target, s[2], s[2]),
            'e.g. "Alex left the team; agreed in our meeting"', 'Release it')
        if reason:
            self.act(['cell', 'release', target, '--force', '--reason', reason],
                     'Release %s' % target)


class TasksPage(Page):
    title = 'Tasks'

    def __init__(self, hub):
        Page.__init__(self, hub)
        paned = Gtk.Paned()
        self.list = Gtk.ListBox()
        self.list.connect('row-selected', lambda lb, row: self.show_task(row))
        left = scrolled(self.list)
        left.set_size_request(260, -1)
        paned.pack1(left, False, False)
        self.form = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        self.form.set_border_width(10)
        paned.pack2(scrolled(self.form), True, False)
        self.pack_start(paned, True, True, 0)
        self.tasks = []
        self.widgets = {}

    def refresh(self):
        clear(self.list)
        clear(self.form)
        if not self.project:
            return
        self.form.pack_start(label('Loading the tasks...', 'forge-muted'), False, False, 0)
        self.form.show_all()
        self.query(['tasks'], self.show_list)

    def show_list(self, r):
        clear(self.list)
        clear(self.form)
        if not r.ok:
            self.form.pack_start(label(r.message(), wrap=True), False, False, 0)
            self.form.show_all()
            return
        self.tasks = r.data
        last_area = None
        order = {'any': 9, 'analog': 1, 'digital': 2, 'integration': 3}
        for t in sorted(r.data, key=lambda t: (order.get(t.get('area'), 5), t.get('title', ''))):
            if t.get('area') != last_area:
                last_area = t.get('area')
                head = Gtk.ListBoxRow()
                head.add(label(AREA_TITLES.get(last_area, last_area or ''), 'forge-heading'))
                head.set_selectable(False)
                head.set_activatable(False)
                self.list.add(head)
            row = Gtk.ListBoxRow()
            row.task = t
            row.add(label('  ' + t.get('title', t.get('id', '?'))))
            row.set_tooltip_text(t.get('description', ''))
            self.list.add(row)
        self.form.pack_start(label('Choose a task on the left.', 'forge-muted'), False, False, 0)
        self.list.show_all()
        self.form.show_all()

    def show_task(self, row):
        clear(self.form)
        self.widgets = {}
        t = getattr(row, 'task', None)
        if t is None:
            return
        self.form.pack_start(label(t.get('title', ''), 'forge-heading'), False, False, 0)
        self.form.pack_start(label(t.get('description', ''), wrap=True), False, False, 0)
        grid = Gtk.Grid(column_spacing=10, row_spacing=8)
        for i, inp in enumerate(t.get('inputs') or []):
            w = self.input_widget(inp)
            self.widgets[inp['name']] = (inp, w)
            text = inp.get('label', inp['name']) + ('' if inp.get('type') == 'bool' else ':')
            if inp.get('type') == 'bool':
                grid.attach(w, 1, i, 1, 1)
            else:
                grid.attach(label(text + (' *' if inp.get('required') else '')), 0, i, 1, 1)
                grid.attach(w, 1, i, 1, 1)
            if inp.get('help'):
                w.set_tooltip_text(inp['help'])
        self.form.pack_start(grid, False, False, 0)
        ws_ok = os.path.isdir(self.project.get('workspace') or '')
        run = button('Run', 'Run this task; its output appears in the panel at the bottom',
                     lambda: self.run_task(t), icon='media-playback-start', suggested=True)
        if t.get('needs_workspace') and not ws_ok:
            run.set_sensitive(False)
            self.form.pack_start(label('This task needs your workspace. Run setup first '
                                       '(Help & settings).', wrap=True), False, False, 0)
        if t.get('interactive'):
            self.form.pack_start(label('This task asks you questions: type your answers in '
                                       'the panel at the bottom.', 'forge-muted', wrap=True),
                                 False, False, 0)
        box = Gtk.Box()
        box.pack_start(run, False, False, 0)
        self.form.pack_start(box, False, False, 6)
        self.preview = label('', 'forge-muted', wrap=True, selectable=True)
        self.form.pack_start(self.preview, False, False, 0)
        self.form.show_all()

    def input_widget(self, inp):
        kind = inp.get('type', 'text')
        if kind == 'bool':
            w = Gtk.CheckButton(label=inp.get('label', inp['name']))
            w.set_active(bool(inp.get('default')))
            return w
        if kind == 'choice':
            w = Gtk.ComboBoxText()
            w.set_hexpand(True)
            src = inp.get('choices_from')
            if src:
                w.append('', 'Loading...')
                w.set_active(0)
                self.query(['choices', src], lambda r, w=w, inp=inp: self.fill_choices(w, inp, r))
            for c in inp.get('choices') or []:
                w.append(c, c)
            return w
        if kind == 'file':
            folder = inp.get('kind') == 'folder' or 'dir' in inp['name']
            w = Gtk.FileChooserButton(title=inp.get('label', inp['name']),
                                      action=Gtk.FileChooserAction.SELECT_FOLDER if folder
                                      else Gtk.FileChooserAction.OPEN)
            start = self.project.get('workspace') or self.repo
            if start and os.path.isdir(start):
                w.set_current_folder(start)
            w.set_hexpand(True)
            return w
        w = Gtk.Entry()
        w.set_hexpand(True)
        if inp.get('default') not in (None, ''):
            w.set_text(str(inp['default']))
        return w

    def fill_choices(self, w, inp, r):
        w.remove_all()
        values = r.data if r.ok else []
        for v in values:
            text = os.path.basename(v) if v.startswith('/') else v
            w.append(v, text)
        if not values:
            w.append('', '(none yet)' if r.ok else '(%s)' % r.message().splitlines()[0])
        default = inp.get('default')
        if default and default in values:
            w.set_active_id(default)
        else:
            w.set_active(0)

    def values(self):
        vals = {}
        for name, (inp, w) in self.widgets.items():
            if isinstance(w, Gtk.CheckButton):
                vals[name] = w.get_active()
            elif isinstance(w, Gtk.ComboBoxText):
                vals[name] = w.get_active_id() or ''
            elif isinstance(w, Gtk.FileChooserButton):
                vals[name] = w.get_filename() or ''
            else:
                vals[name] = w.get_text().strip()
        return vals

    def run_task(self, t):
        try:
            argv = build_command(t, self.values())
        except ValueError as e:
            self.hub.info('Something is missing', str(e))
            return
        if argv and argv[0] == 'forge':
            argv = argv[1:]
        self.preview.set_text('Command: forge ' + ' '.join(shlex.quote(a) for a in argv))
        cwd = self.project.get('workspace') if t.get('cwd') == 'workspace' else self.repo
        self.act(argv, t.get('title', t.get('id')), refresh=True, cwd=cwd)


def build_command(task, values):
    """Fill a task manifest's command template (docs/dev/interfaces.md)."""
    inputs = dict((i['name'], i) for i in task.get('inputs') or [])
    out = []
    for el in task.get('command') or []:
        m = re.fullmatch(r'\{(\w+)(?:\.(\d))?\}', el)
        if not m:
            out.append(re.sub(r'\{(\w+)\}', lambda mm: str(values.get(mm.group(1), '')), el))
            continue
        name, part = m.group(1), m.group(2)
        inp = inputs.get(name, {})
        v = values.get(name, inp.get('default', ''))
        if inp.get('type') == 'bool':
            if v and inp.get('flag'):
                out.append(inp['flag'])
            continue
        v = '' if v is None else str(v)
        if part is not None:
            pieces = v.split('/', 1)
            v = pieces[int(part)] if len(pieces) > int(part) else ''
        if v == '':
            if inp.get('required'):
                raise ValueError('Please fill in "%s".' % inp.get('label', name))
            continue
        out.append(v)
    return out


class SyncPage(Page):
    title = 'Sync'
    WORDS = {'modified': 'changed', 'added': 'new', 'deleted': 'deleted',
             'untracked': 'new', 'conflict': 'CONFLICT: both changed it'}

    def __init__(self, hub):
        Page.__init__(self, hub)
        self.summary = label('', 'forge-heading', wrap=True)
        self.pack_start(self.summary, False, False, 0)
        self.detail = label('', 'forge-muted', wrap=True)
        self.pack_start(self.detail, False, False, 0)
        bar = Gtk.Box(spacing=6)
        self.b_pull = button('Get latest', 'Download your teammates\' shared work into this '
                             'project. Save and close your cells in Virtuoso first.', self.pull,
                             icon='go-down', suggested=True)
        self.b_share = button('Share my work...', 'Choose which of your changes to send to the '
                              'team, with a short note about what you did', self.share,
                              icon='go-up', suggested=True)
        self.b_check = button('Check for new work', 'Ask GitHub whether teammates shared '
                              'anything new (does not change your files)',
                              lambda: self.refresh(fetch=True), icon='view-refresh')
        self.b_hist = button('History', 'Everything shared in this project, newest first',
                             lambda: self.hub.show_history(self.project, None),
                             icon='document-open-recent')
        for b in (self.b_pull, self.b_share, self.b_check, self.b_hist):
            bar.pack_start(b, False, False, 0)
        self.pack_start(bar, False, False, 0)
        self.pack_start(label('Your changes that are not shared yet', 'forge-heading'),
                        False, False, 6)
        self.empty = label('', 'forge-muted')
        self.pack_start(self.empty, False, False, 0)
        self.store = Gtk.ListStore(str, str, str)  # what, status, target
        self.view = Gtk.TreeView(model=self.store)
        for i, t in enumerate(('What changed', 'Change')):
            c = Gtk.TreeViewColumn(t, Gtk.CellRendererText(), text=i)
            c.set_expand(i == 0)
            self.view.append_column(c)
        self.view.get_selection().connect('changed', lambda *_: self.update_buttons())
        self.pack_start(scrolled(self.view, 140), True, True, 0)
        bar = Gtk.Box(spacing=6)
        self.b_discard = button('Throw away this change...', 'Put the selected cell or file '
                                'back the way it was last shared. Your edits to it are lost.',
                                self.discard, icon='edit-undo', destructive=True)
        self.b_mine = button('Keep my version', 'For a conflict: keep your version of the '
                             'selected cell or file and drop the teammate\'s',
                             lambda: self.resolve('--mine'))
        self.b_theirs = button('Keep the team\'s version', 'For a conflict: take the version '
                               'from GitHub and drop yours', lambda: self.resolve('--theirs'))
        for b in (self.b_discard, self.b_mine, self.b_theirs):
            bar.pack_start(b, False, False, 0)
        self.pack_start(bar, False, False, 0)
        self.status = None

    def refresh(self, fetch=False):
        self.store.clear()
        self.status = None
        self.empty.set_text('')
        if not self.project:
            return
        self.summary.set_text('Checking...' if not fetch else 'Asking GitHub for new work...')
        self.detail.set_text('')
        self.update_buttons()
        self.query(['sync', 'status'] + (['--fetch'] if fetch else []), self.show)

    def show(self, r):
        self.store.clear()
        if not r.ok:
            self.summary.set_text('Sharing is not available for this project.')
            self.detail.set_text(r.message())
            self.update_buttons()
            return
        s = self.status = r.data
        self.hub.update_badges(self.project, status=s)
        parts = []
        behind, ahead = s.get('behind') or 0, s.get('ahead') or 0
        changes = s.get('changes') or []
        pending = s.get('pending_conflicts') or []
        if pending:
            parts.append('%d conflict%s wait%s for your choice: select %s below and keep your '
                         'version or the team\'s.' % (len(pending), '' if len(pending) == 1
                                                      else 's', 's' if len(pending) == 1
                                                      else '', 'it' if len(pending) == 1
                                                      else 'each'))
        if s.get('in_progress'):
            parts.append('A merge of your work and the team\'s is not finished.')
        work = s.get('behind_work', behind)
        if work:
            parts.append('Teammates shared %d update%s you do not have yet.'
                         % (work, '' if work == 1 else 's'))
        elif behind:
            parts.append('Teammates changed who is editing which cell; choose Get latest.')
        if changes:
            parts.append('You have %d unshared change%s.' % (len(changes),
                                                              '' if len(changes) == 1 else 's'))
        elif ahead:
            parts.append('Some of your work is ready but not sent to GitHub yet.')
        self.summary.set_text(' '.join(parts) or 'Everything is up to date and shared.')
        det = []
        if s.get('open_cells'):
            det.append('Open in Virtuoso: %s. Close them (or save) before "Get latest".' %
                       ', '.join('%s/%s' % (c.get('lib'), c.get('cell'))
                                 for c in s['open_cells']))
        if s.get('fetch_error'):
            det.append('Could not reach GitHub: %s.' % s['fetch_error'])
        elif s.get('last_fetch'):
            det.append('Last checked with GitHub %s.' % ago(s['last_fetch']))
        det.append('Branch %s.' % (s.get('branch') or '?'))
        self.detail.set_text(' '.join(det))
        words = self.WORDS
        listed = set()
        for c in pending:
            listed.add(cell_target(c))
            self.store.append([conflict_words(c), words['conflict'], cell_target(c)])
        for c in changes:
            if cell_target(c) in listed:
                continue
            what = ('cell %s/%s' % (c.get('lib'), c.get('cell')) if c.get('kind') == 'cell'
                    else c.get('path', ''))
            self.store.append([what, words.get(c.get('status'), c.get('status', '')),
                               cell_target(c)])
        self.empty.set_text('' if len(self.store) else 'Nothing waiting to be shared.')
        if pending:
            # Conflicts are listed first; selecting one shows Keep mine/theirs.
            self.view.get_selection().select_path(Gtk.TreePath.new_first())
        self.update_buttons()

    def selected(self):
        model, it = self.view.get_selection().get_selected()
        return None if it is None else model[it][:]

    def update_buttons(self):
        s = self.status or {}
        sel = self.selected()
        conflict = bool(sel and sel[1].startswith('CONFLICT'))
        ok = self.status is not None
        self.b_pull.set_sensitive(ok)
        self.b_share.set_sensitive(ok and bool(s.get('changes') or s.get('ahead')))
        self.b_discard.set_sensitive(bool(sel) and not conflict)
        self.b_mine.set_visible(conflict)
        self.b_theirs.set_visible(conflict)
        # One suggested (blue) action at a time: the next sensible step.
        nxt = None
        if ok and not s.get('pending_conflicts'):
            nxt = self.b_pull if s.get('behind') else \
                self.b_share if (s.get('changes') or s.get('ahead')) else None
        for b in (self.b_pull, self.b_share):
            sc = b.get_style_context()
            (sc.add_class if b is nxt else sc.remove_class)('suggested-action')

    def pull(self):
        self.act(['sync', 'pull'], 'Get latest')

    def share(self):
        dlg = self.hub.make_share_dialog(self.project, self.status or {})
        resp = dlg.run()
        msg, paths, all_selected = dlg.get_choice()
        dlg.destroy()
        if resp != Gtk.ResponseType.OK:
            return
        if not msg:
            self.hub.info('Add a note', 'Write a short note about what you changed, so your '
                          'teammates know.')
            return
        args = ['sync', 'share', '-m', msg]
        if not all_selected:
            if not paths:
                return
            args += ['--paths'] + paths
        self.act(args, 'Share my work')

    def discard(self):
        sel = self.selected()
        if sel and self.hub.confirm('Throw away your changes to %s?' % sel[0],
                                    'It goes back to the version last shared with the team. '
                                    'This cannot be undone.', 'Throw them away'):
            self.act(['sync', 'discard', sel[2], '--yes'], 'Throw away changes to %s' % sel[0])

    def resolve(self, which):
        sel = self.selected()
        if sel and self.hub.confirm('Keep %s version of %s?' % (
                'your' if which == '--mine' else 'the team\'s', sel[0]),
                'The other version of %s is dropped.' % sel[0], 'Keep it'):
            repo = self.repo
            self.act(['sync', 'resolve', sel[2], which], 'Resolve %s' % sel[0],
                     then=lambda rc: rc == 0 and self.hub.check_conflicts(
                         repo, 'Resolve %s' % sel[0], rc, ''))


class HelpPage(Page):
    title = 'Help & settings'

    def __init__(self, hub):
        Page.__init__(self, hub)
        grid = Gtk.Grid(column_spacing=14, row_spacing=10)
        rows = [
            ('Check my setup', 'Checks your account, this project and the tools, and says '
             'what to fix', 'emblem-default', lambda: self.act(['doctor'], 'Check my setup',
                                                               refresh=False)),
            ('Test each tool', 'Starts each tool once, without windows, to prove it works '
             '(a few minutes)', 'system-run', lambda: self.act(['doctor', '--run'],
                                                               'Test each tool', refresh=False)),
            ('Run setup again', 'Re-creates your workspace and installs missing pieces. Use it '
             'after the project\'s tools or settings changed.', 'system-software-install',
             lambda: self.act(['setup'], 'Run setup again')),
            ('Set up GitHub access', 'Makes the SSH key that lets you share work on GitHub. '
             'It asks you questions in the panel below.', 'dialog-password',
             lambda: self.act(['github-ssh'], 'Set up GitHub access', refresh=False)),
            ('Desktop shortcuts', 'Puts Forge Silicon and this project\'s Virtuoso on your '
             'desktop', 'user-desktop', lambda: self.act(['desktop', '--icons'],
                                                         'Desktop shortcuts', refresh=False)),
            ('Open the documentation', 'Guides for getting started, sharing work and the '
             'tools', 'help-browser', self.open_docs),
        ]
        for i, (text, tip, icon, fn) in enumerate(rows):
            grid.attach(button(text, tip, fn, icon=icon), 0, i, 1, 1)
            grid.attach(label(tip, 'forge-muted', wrap=True), 1, i, 1, 1)
        i = len(rows)
        self.b_update = button('Update Forge tools', 'Download the newest Forge tools (this '
                               'window and the forge commands). Your projects are not '
                               'changed.', self.update, icon='software-update-available')
        self.update_note = label('Checking for updates...', 'forge-muted', wrap=True)
        grid.attach(self.b_update, 0, i, 1, 1)
        grid.attach(self.update_note, 1, i, 1, 1)
        self.locking = label('', 'forge-muted', wrap=True)
        lk = label('Cell locking', 'forge-heading')
        lk.set_valign(Gtk.Align.START)
        lk.set_margin_top(12)
        self.locking.set_valign(Gtk.Align.START)
        self.locking.set_margin_top(14)
        grid.attach(lk, 0, i + 1, 1, 1)
        grid.attach(self.locking, 1, i + 1, 1, 1)
        self.pack_start(grid, False, False, 0)
        self.version = label('', 'forge-muted', selectable=True)
        self.pack_end(self.version, False, False, 0)
        self.checked = False

    def act(self, args, title, refresh=True, then=None, cwd=None):
        if self.project:
            return Page.act(self, args, title, refresh, then, cwd)
        return self.hub.panel.run(self.forge.argv(args), title, None,
                                  lambda rc, err: self.hub.report(title, rc, err))

    def refresh(self):
        if not self.checked:
            self.checked = True
            in_background(lambda: self.forge.run(['version'], timeout=30),
                          lambda r: self.version.set_text(
                              'Forge tools %s   (%s)' % (r.out.strip() if r.rc == 0 else '?',
                                                         MASTER)))
            in_background(lambda: self.forge.run(['update-tools', '--check'], timeout=60),
                          self.show_update)

    BACKENDS = {
        'claims': 'Claim files: "Edit a cell" records your name in the project on GitHub '
                  '(analog/claims); teammates see the cell read-only until you choose '
                  '"Done editing".',
        'lfs': 'Git LFS locks on GitHub: "Edit a cell" locks it on GitHub; teammates see it '
               'read-only until you choose "Done editing". Needs git-lfs (Run setup again '
               'installs it).',
    }

    def set_project(self, p):
        Page.set_project(self, p)
        self.show_backend(p, None)

    def show_backend(self, p, status):
        if not p:
            self.locking.set_text('Choose a project to see how its cells are locked.')
        elif 'analog' not in (p.get('areas') or []):
            self.locking.set_text('This project has no analog part, so no cells to lock.')
        elif status is None:
            self.locking.set_text('Checking...')
        else:
            b = status.get('backend')
            self.locking.set_text('%s (FORGE_LOCK_BACKEND=%s)' % (
                self.BACKENDS.get(b, 'Not reported by these Forge tools.'), b or '?'))

    def show_update(self, r):
        sc = self.b_update.get_style_context()
        if r.rc == 10:
            self.update_note.set_text('An update is available%s. Close your tools first, '
                                      'then press Update.' % (': ' + r.out.strip().splitlines()[-1]
                                                              if r.out.strip() else ''))
            sc.add_class('suggested-action')
            self.hub.help_badge(True)
        elif r.rc == 0:
            self.update_note.set_text('Your Forge tools are up to date.')
        else:
            self.update_note.set_text('Could not check for updates: %s' % r.message())

    def update(self):
        def after(rc):
            self.checked = False
            if rc == 0:
                self.hub.info('Forge tools updated', 'Close this window and open Forge '
                              'Silicon again to use the new version.')
        self.act(['update-tools'], 'Update Forge tools', refresh=False, then=after)

    def open_docs(self):
        docs = os.path.join(MASTER, 'docs')
        for name in ('index.html', 'getting-started.md', 'README.md'):
            if os.path.exists(os.path.join(docs, name)):
                open_file(os.path.join(docs, name))
                return
        open_file(docs if os.path.isdir(docs) else MASTER)


# ------------------------------------------------------------------- window

class Hub(Gtk.Window):
    def __init__(self):
        Gtk.Window.__init__(self, title=APP_TITLE)
        self.set_default_size(1180, 820)
        if os.path.exists(ICON):
            try:
                self.set_icon_from_file(ICON)
            except GLib.Error:
                pass
        self.forge = Forge()
        self.projects = []
        self.project = None
        self.state = {}      # checkout -> {"status", "cells", "running"}
        self.rows = {}       # checkout -> sidebar row

        prov = Gtk.CssProvider()
        prov.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), prov,
                                                 Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        header = Gtk.HeaderBar(show_close_button=True)
        header.get_style_context().add_class('forge-header')
        brand = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        brand.set_valign(Gtk.Align.CENTER)
        name = label('Forge Silicon <span foreground="#FD8D3A">Design Hub</span>',
                     'forge-brand', markup=True)
        name.set_halign(Gtk.Align.CENTER)
        self.subtitle = label('Choose a project on the left', 'forge-brand-sub')
        self.subtitle.set_halign(Gtk.Align.CENTER)
        self.subtitle.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        brand.pack_start(name, False, False, 0)
        brand.pack_start(self.subtitle, False, False, 0)
        header.set_custom_title(brand)
        if os.path.exists(ICON):
            try:
                header.pack_start(Gtk.Image.new_from_pixbuf(
                    GdkPixbuf.Pixbuf.new_from_file_at_size(ICON, 24, 24)))
            except GLib.Error:
                pass
        self.header = header
        self.set_titlebar(header)

        # Sidebar: my projects.
        side = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        side.set_border_width(8)
        side.set_size_request(270, -1)
        top = Gtk.Box()
        top.pack_start(label('My projects', 'forge-heading'), False, False, 0)
        top.pack_end(button('', 'Check all projects again (also asks GitHub for new work). '
                            'Shortcut: F5',
                            lambda: self.refresh_projects(fetch=True), icon='view-refresh'),
                     False, False, 0)
        side.pack_start(top, False, False, 0)
        self.plist = Gtk.ListBox()
        self.plist.connect('row-selected', self.on_project_selected)
        side.pack_start(scrolled(self.plist), True, True, 0)
        side.pack_start(button('Join a project...', 'Get a copy of a team project from the '
                               'Forge project list and set it up for you', self.join,
                               icon='list-add'), False, False, 0)
        side.pack_start(button('New project...', 'Start a brand-new project (for project '
                               'leads)', self.new_project, icon='document-new'), False, False, 0)

        self.notebook = Gtk.Notebook()
        self.launch_page = LaunchPage(self)
        self.files_page = FilesPage(self)
        self.cells_page = CellsPage(self)
        self.tasks_page = TasksPage(self)
        self.sync_page = SyncPage(self)
        self.help_page = HelpPage(self)
        self.pages = [self.launch_page, self.files_page, self.cells_page, self.tasks_page,
                      self.sync_page, self.help_page]
        self.tab_labels = {}
        for pg in self.pages:
            tl = Gtk.Label(label=pg.title)
            self.tab_labels[pg] = tl
            self.notebook.append_page(pg, tl)

        h = Gtk.Paned()
        h.pack1(side, False, False)
        h.pack2(self.notebook, True, False)
        self.panel = RunPanel(self)
        v = Gtk.Paned(orientation=Gtk.Orientation.VERTICAL)
        v.pack1(h, True, False)
        v.pack2(self.panel, False, False)
        self.panel.set_size_request(-1, 130)
        self.add(v)
        self.connect('delete-event', self.on_close)
        keys = Gtk.AccelGroup()
        self.add_accel_group(keys)
        for spec, fn in (('F5', self.refresh_all), ('<Control>r', self.refresh_all),
                         ('F1', self.help_page.open_docs),
                         ('<Control>q', self.close_from_key), ('<Control>w', self.close_from_key)):
            k, mods = Gtk.accelerator_parse(spec)
            keys.connect(k, mods, Gtk.AccelFlags.VISIBLE, lambda *_a, fn=fn: (fn(), True)[1])
        self.help_page.refresh()
        self.refresh_projects(fetch=True)
        GLib.timeout_add_seconds(60, self.periodic)

    # dialogs -------------------------------------------------------------
    def _message(self, kind, title, text, buttons=Gtk.ButtonsType.OK):
        if SELFTEST['on']:
            print('[dialog] %s: %s' % (title, text))
            return Gtk.ResponseType.OK
        dlg = Gtk.MessageDialog(transient_for=self, modal=True, message_type=kind,
                                buttons=buttons, text=title)
        dlg.format_secondary_text(text)
        resp = dlg.run()
        dlg.destroy()
        return resp

    def info(self, title, text):
        self._message(Gtk.MessageType.INFO, title, text)

    def confirm(self, title, text, ok_label):
        if SELFTEST['on']:
            return False
        dlg = Gtk.MessageDialog(transient_for=self, modal=True,
                                message_type=Gtk.MessageType.WARNING,
                                buttons=Gtk.ButtonsType.NONE, text=title)
        dlg.format_secondary_text(text)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        b = dlg.add_button(ok_label, Gtk.ResponseType.OK)
        b.get_style_context().add_class('destructive-action')
        resp = dlg.run()
        dlg.destroy()
        return resp == Gtk.ResponseType.OK

    def ask_text(self, title, text, placeholder, ok_label):
        dlg = Gtk.MessageDialog(transient_for=self, modal=True,
                                message_type=Gtk.MessageType.QUESTION,
                                buttons=Gtk.ButtonsType.NONE, text=title)
        dlg.format_secondary_text(text)
        entry = Gtk.Entry()
        entry.set_placeholder_text(placeholder)
        dlg.get_message_area().pack_start(entry, False, False, 0)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        dlg.add_button(ok_label, Gtk.ResponseType.OK)
        dlg.show_all()
        resp = dlg.run()
        text = entry.get_text().strip()
        dlg.destroy()
        return text if resp == Gtk.ResponseType.OK else None

    def report(self, title, rc, err):
        """Tell the user how a command ended (contract: stderr in a dialog)."""
        if rc == 0:
            return
        tail = '\n'.join((err or '').strip().splitlines()[-25:])
        if rc == 3:
            # Exit 3 is a refusal; name the common case plainly.
            head = ('Someone else is editing this cell' if 'is being edited by' in tail
                    else 'Forge stopped this to protect your work')
            self._message(Gtk.MessageType.WARNING, head,
                          (tail or 'A safety check refused "%s".' % title) +
                          '\n\nNothing was changed.')
        elif rc in (130, 143, 128 + 15):
            return
        else:
            self._message(Gtk.MessageType.ERROR, '"%s" did not finish' % title,
                          (tail or 'It stopped with exit code %d.' % rc) +
                          '\n\nThe full output is in the panel at the bottom of the window.')

    # conflicts -----------------------------------------------------------
    def check_conflicts(self, repo, title, rc, err):
        """After a command that pulls: if conflicts wait for a choice, ask
        about each one (Keep mine / Keep theirs); else report rc as usual."""
        def done(r):
            pending = (r.data or {}).get('pending_conflicts') if r.ok else None
            if pending:
                self.resolve_next(repo, pending)
            else:
                self.report(title, rc, err)
            self.refresh_current()
        in_background(lambda: self.forge.json(['sync', 'status'], repo, timeout=90), done)

    KEEP_MINE, KEEP_THEIRS = 1, 2

    def make_conflict_dialog(self, c, total):
        what = conflict_words(c)
        dlg = Gtk.MessageDialog(transient_for=self, modal=True,
                                message_type=Gtk.MessageType.WARNING,
                                buttons=Gtk.ButtonsType.NONE,
                                text='You and a teammate both changed %s' % what)
        if c.get('kind') == 'cell':
            body = ('Virtuoso cells cannot be combined, so keep one version of the whole cell '
                    '(all its views):\n\n'
                    'Keep mine: your version is kept and shared next time you share; your '
                    'teammate\'s changes to this cell are dropped.\n'
                    'Keep theirs: you get your teammate\'s version; your changes to this cell '
                    'are lost.')
        else:
            body = ('Both versions changed the same lines, so keep one of them:\n\n'
                    'Keep mine: your version of the file is kept; your teammate\'s changes '
                    'to it are dropped.\n'
                    'Keep theirs: you get your teammate\'s version; your changes to it are '
                    'lost.')
        if total > 1:
            body += '\n\n%d conflicts are waiting; Forge asks about each one.' % total
        body += '\n\nNot sure? Choose "Decide later", ask your teammate, and use the Sync tab.'
        dlg.format_secondary_text(body)
        dlg.add_button('Decide later', Gtk.ResponseType.CANCEL)
        dlg.add_button('Keep theirs', self.KEEP_THEIRS)
        mine = dlg.add_button('Keep mine', self.KEEP_MINE)
        mine.get_style_context().add_class('suggested-action')
        dlg.set_default_response(Gtk.ResponseType.CANCEL)
        return dlg

    def resolve_next(self, repo, pending):
        c = pending[0]
        target = cell_target(c)
        if SELFTEST['on']:
            print('[conflict] %s (%d waiting)' % (target, len(pending)))
            SELFTEST.setdefault('conflicts', []).append(target)
            return
        dlg = self.make_conflict_dialog(c, len(pending))
        dlg.show_all()
        resp = dlg.run()
        dlg.destroy()
        if resp not in (self.KEEP_MINE, self.KEEP_THEIRS):
            self.info('Conflicts are waiting', 'Your files are unchanged. When you have '
                      'decided, open the Sync tab, select each conflict and keep your '
                      'version or the team\'s.')
            return
        which = '--mine' if resp == self.KEEP_MINE else '--theirs'
        title = 'Keep %s version of %s' % ('my' if resp == self.KEEP_MINE else 'the team\'s',
                                           conflict_words(c))

        def done(rc, err):
            if rc in (0, 1):
                self.check_conflicts(repo, title, rc, err)  # the next one, if any
            else:
                self.report(title, rc, err)
                self.refresh_current()
        self.panel.run(self.forge.argv(['sync', 'resolve', target, which], repo), title,
                       repo, done)

    # projects ------------------------------------------------------------
    def refresh_projects(self, fetch=False):
        def done(r):
            if not r.ok:
                self.projects = []
                self.show_projects(r.message())
                return
            self.projects = [p for p in r.data if isinstance(p, dict)]
            self.show_projects(None)
            for p in self.projects:
                self.refresh_status(p, fetch)
        in_background(lambda: self.forge.json(['list'], timeout=60), done)

    def show_projects(self, problem):
        keep = self.project and self.project.get('checkout')
        clear(self.plist)
        self.rows = {}
        if problem:
            self.plist.add(label(problem, wrap=True))
        elif not self.projects:
            self.plist.add(label('No projects yet. Choose "Join a project..." below.',
                                 'forge-muted', wrap=True))
        select = None
        for p in self.projects:
            row = Gtk.ListBoxRow()
            row.project = p
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
            box.set_border_width(6)
            box.pack_start(label('<b>%s</b>' % GLib.markup_escape_text(
                p.get('title') or p.get('project', '?')), markup=True), False, False, 0)
            areas = ', '.join(AREA_TITLES.get(a, a) for a in p.get('areas') or [])
            box.pack_start(label('%s  %s' % (p.get('project', ''), areas), 'forge-muted'),
                           False, False, 0)
            badges = Gtk.FlowBox()
            badges.set_selection_mode(Gtk.SelectionMode.NONE)
            badges.set_max_children_per_line(3)
            box.pack_start(badges, False, False, 0)
            row.badges = badges
            if not p.get('exists', True):
                badges.add(badge('folder missing', 'problem'))
                row.set_tooltip_text('The folder %s is gone.' % p.get('checkout'))
            else:
                row.set_tooltip_text(p.get('checkout'))
            row.add(box)
            self.plist.add(row)
            self.rows[p.get('checkout')] = row
            if select is None or p.get('checkout') == keep:
                select = row
        self.plist.show_all()
        if select is not None:
            self.plist.select_row(select)
        else:
            self.set_project(None)

    def on_project_selected(self, lb, row):
        p = getattr(row, 'project', None)
        if p is not None and p is not self.project:
            self.set_project(p)

    def set_project(self, p):
        self.project = p
        if p:
            where = p.get('checkout') or ''
            home = os.path.expanduser('~')
            if where.startswith(home + os.sep):
                where = '~' + where[len(home):]
            self.subtitle.set_text('%s   (%s)' % (p.get('title') or p.get('project'), where))
        else:
            self.subtitle.set_text('Choose a project on the left')
        areas = (p or {}).get('areas') or []
        self.cells_page.set_visible(p is None or 'analog' in areas)
        for pg in self.pages:
            pg.set_project(p)

    def refresh_current(self):
        if self.project:
            self.refresh_status(self.project)
            for pg in (self.launch_page, self.files_page, self.cells_page, self.sync_page):
                pg.refresh()

    def refresh_status(self, p, fetch=False):
        repo = p.get('checkout')
        if not p.get('exists', True):
            return

        def work():
            st = self.forge.json(['sync', 'status'] + (['--fetch'] if fetch else []),
                                 repo, timeout=90)
            cells = self.forge.json(['cell', 'list'], repo, timeout=60) \
                if 'analog' in (p.get('areas') or []) else None
            running = self.forge.json(['running'], repo, timeout=30)
            return (st, cells, running)

        def done(res):
            if isinstance(res, Result):
                return
            st, cells, running = res
            self.update_badges(p, status=st.data if st.ok else None,
                               cells=cells.data if cells is not None and cells.ok else None,
                               running=running.data if running.ok else None,
                               problem=None if st.ok else ('' if st.unavailable else
                                                           'cannot check'))
        in_background(work, done)

    def update_badges(self, p, status=None, cells=None, running=None, problem=None):
        if not p:
            return
        st = self.state.setdefault(p.get('checkout'), {})
        if status is not None:
            st['status'] = status
        if cells is not None:
            st['cells'] = cells
        if running is not None:
            st['running'] = running
        if problem is not None:
            st['problem'] = problem
        if status is not None and p is self.project:
            self.help_page.show_backend(p, status)
        row = self.rows.get(p.get('checkout'))
        if row is None:
            return
        clear(row.badges)
        s = st.get('status') or {}
        if not p.get('exists', True):
            row.badges.add(badge('folder missing', 'problem'))
        if s.get('in_progress') or s.get('pending_conflicts') or any(
                c.get('status') == 'conflict' for c in s.get('changes') or []):
            row.badges.add(badge('needs attention', 'problem'))
        work = s.get('behind_work', s.get('behind') or 0)
        if work:
            row.badges.add(badge('%d new from team' % work, 'behind'))
        n = len(s.get('changes') or [])
        if n:
            row.badges.add(badge('%d unshared' % n, 'unshared'))
        mine = [c for c in st.get('cells') or [] if c.get('mine')]
        if mine:
            row.badges.add(badge('editing %d cell%s' % (len(mine), '' if len(mine) == 1
                                                         else 's'), 'editing'))
        if s.get('open_cells') or any(t.get('tool') == 'virtuoso'
                                      for t in st.get('running') or []):
            row.badges.add(badge('open in Virtuoso', 'open'))
        if st.get('problem'):
            row.badges.add(badge(st['problem'], 'problem'))
        tips = []
        if s.get('pending_conflicts'):
            tips.append('Conflicts wait for your choice: open Sync.')
        if work:
            tips.append('Teammates shared %d update(s): open Sync and choose Get latest.'
                        % work)
        if n:
            tips.append('You have %d change(s) not shared yet.' % n)
        row.set_tooltip_text('\n'.join([p.get('checkout') or ''] + tips))
        row.badges.show_all()

    def periodic(self):
        for p in self.projects:
            self.refresh_status(p)
        if self.project:
            self.launch_page.load_running()
        return True

    def show_page(self, page):
        self.notebook.set_current_page(self.pages.index(page))

    def help_badge(self, on):
        self.tab_labels[self.help_page].set_markup(
            'Help &amp; settings' + (' <span foreground="#dc2626">(update)</span>' if on else ''))

    # project-independent dialogs -----------------------------------------
    def show_history(self, p, target):
        if not p:
            return
        dlg = Gtk.Dialog(title='History' + (' of %s' % target if target else ''),
                         transient_for=self, modal=False)
        dlg.add_button('Close', Gtk.ResponseType.CLOSE)
        dlg.set_default_size(820, 460)
        store = Gtk.ListStore(str, str, str, str)
        view = Gtk.TreeView(model=store)
        for i, t in enumerate(('When', 'Who', 'What they did', 'Cells')):
            c = Gtk.TreeViewColumn(t, Gtk.CellRendererText(), text=i)
            c.set_resizable(True)
            c.set_expand(i == 2)
            view.append_column(c)
        note = label('Loading...', 'forge-muted')
        area = dlg.get_content_area()
        area.set_border_width(10)
        area.pack_start(note, False, False, 4)
        area.pack_start(scrolled(view), True, True, 0)
        dlg.connect('response', lambda d, r: d.destroy())
        dlg.show_all()
        args = ['sync', 'log', '-n', '100'] + ([target] if target else [])

        def done(r):
            if not r.ok:
                note.set_text(r.message())
                return
            note.set_text('' if r.data else 'No history yet.')
            for c in r.data:
                store.append([when(c.get('date')), c.get('author', ''), c.get('subject', ''),
                              ', '.join(c.get('cells') or [])])
        in_background(lambda: self.forge.json(args, p.get('checkout')), done)
        return dlg

    def make_cell_picker(self, p):
        dlg = Gtk.Dialog(title='Edit a cell', transient_for=self, modal=True)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        dlg.add_button('Edit this cell', Gtk.ResponseType.OK)
        dlg.set_default_size(460, -1)
        area = dlg.get_content_area()
        area.set_spacing(8)
        area.set_border_width(12)
        area.pack_start(label('Choose the cell you want to change. Forge first gets the '
                              'team\'s latest version, then marks it as yours so nobody else '
                              'edits it at the same time.', wrap=True), False, False, 0)
        combo = Gtk.ComboBoxText.new_with_entry()
        combo.get_child().set_placeholder_text('library/cell')
        area.pack_start(combo, False, False, 0)

        def fill(r):
            for v in (r.data if r.ok else []):
                combo.append(v, v)
        in_background(lambda: self.forge.json(['choices', 'analog-cells'],
                                              p.get('checkout')), fill)
        dlg.get_target = lambda: (combo.get_active_id() or
                                  combo.get_child().get_text().strip())
        return dlg

    def make_share_dialog(self, p, status):
        dlg = Gtk.Dialog(title='Share my work', transient_for=self, modal=True)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        ok = dlg.add_button('Share with the team', Gtk.ResponseType.OK)
        ok.get_style_context().add_class('suggested-action')
        dlg.set_default_size(640, 460)
        area = dlg.get_content_area()
        area.set_spacing(8)
        area.set_border_width(12)
        area.pack_start(label('Tick the changes to share. Save your cells in Virtuoso first; '
                              'Forge also gets the team\'s latest work before sending yours.',
                              wrap=True), False, False, 0)
        store = Gtk.ListStore(bool, str, str, str)  # share, what, status, path
        for c in status.get('changes') or []:
            what = ('cell %s/%s' % (c.get('lib'), c.get('cell')) if c.get('kind') == 'cell'
                    else c.get('path', ''))
            store.append([True, what, SyncPage.WORDS.get(c.get('status'), c.get('status', '')),
                          c.get('path', '')])
        view = Gtk.TreeView(model=store)
        tog = Gtk.CellRendererToggle()
        tog.connect('toggled', lambda r, path: store.set_value(
            store.get_iter(path), 0, not store[path][0]))
        view.append_column(Gtk.TreeViewColumn('Share', tog, active=0))
        for i, t in ((1, 'What changed'), (2, 'Change')):
            c = Gtk.TreeViewColumn(t, Gtk.CellRendererText(), text=i)
            c.set_expand(i == 1)
            view.append_column(c)
        area.pack_start(scrolled(view, 180), True, True, 0)
        if not len(store) and status.get('ahead'):
            area.pack_start(label('Your saved work (%d save%s) will be sent.' % (
                status['ahead'], '' if status['ahead'] == 1 else 's')), False, False, 0)
        area.pack_start(label('What did you do? (one line, for your teammates)'),
                        False, False, 0)
        entry = Gtk.Entry()
        entry.set_placeholder_text('e.g. "Finished the comparator layout"')
        area.pack_start(entry, False, False, 0)

        def choice():
            paths = [row[3] for row in store if row[0]]
            return entry.get_text().strip(), paths, all(row[0] for row in store)
        dlg.get_choice = choice
        dlg.store = store
        dlg.show_all()
        return dlg

    def join(self):
        dlg = Gtk.Dialog(title='Join a project', transient_for=self, modal=True)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        ok = dlg.add_button('Join', Gtk.ResponseType.OK)
        ok.get_style_context().add_class('suggested-action')
        ok.set_sensitive(False)
        dlg.set_default_size(720, 420)
        area = dlg.get_content_area()
        area.set_spacing(8)
        area.set_border_width(12)
        area.pack_start(label('Choose a project. Forge copies it from GitHub into your '
                              'projects folder and sets up your workspace. The first time '
                              'can take a few minutes.', wrap=True), False, False, 0)
        store = Gtk.ListStore(str, str, str, str, bool)  # title, name, areas, status, joined
        view = Gtk.TreeView(model=store)
        for i, t in enumerate(('Project', 'Name', 'Design areas', 'Status')):
            c = Gtk.TreeViewColumn(t, Gtk.CellRendererText(), text=i)
            c.set_expand(i == 0)
            view.append_column(c)
        note = label('Loading the project list...', 'forge-muted', wrap=True)
        area.pack_start(scrolled(view, 220), True, True, 0)
        area.pack_start(note, False, False, 0)

        def sel_changed(selection):
            model, it = selection.get_selected()
            ok.set_sensitive(it is not None and not model[it][4])
        view.get_selection().connect('changed', sel_changed)

        def fill(r):
            if not r.ok:
                note.set_text(r.message())
                return
            for c in r.data:
                store.append([c.get('title') or c.get('name'), c.get('name', ''),
                              ', '.join(AREA_TITLES.get(a, a) for a in c.get('areas') or []),
                              'you have it' if c.get('joined') else
                              (c.get('status') or ''), bool(c.get('joined'))])
            note.set_text('Projects marked "you have it" are already in your list.'
                          if r.data else 'The project list is empty. Ask your project lead.')
        in_background(lambda: self.forge.json(['catalog'], timeout=60), fill)
        dlg.show_all()
        dlg.view = view
        if SELFTEST['on']:
            return dlg
        resp = dlg.run()
        model, it = view.get_selection().get_selected()
        name = model[it][1] if it is not None else None
        dlg.destroy()
        if resp == Gtk.ResponseType.OK and name:
            self.panel.run(self.forge.argv(['join', name]), 'Join %s' % name, None,
                           lambda rc, err: (self.report('Join %s' % name, rc, err),
                                            self.refresh_projects()))

    def new_project(self):
        dlg = Gtk.Dialog(title='New project', transient_for=self, modal=True)
        dlg.add_button('Cancel', Gtk.ResponseType.CANCEL)
        ok = dlg.add_button('Create project', Gtk.ResponseType.OK)
        ok.get_style_context().add_class('suggested-action')
        area = dlg.get_content_area()
        area.set_border_width(12)
        area.set_spacing(8)
        area.pack_start(label('For project leads: makes a new, empty project with the '
                              'folders you choose. Share it on GitHub afterwards and add it to '
                              'the Forge project list so teammates can join.', wrap=True),
                        False, False, 0)
        grid = Gtk.Grid(column_spacing=10, row_spacing=8)
        name = Gtk.Entry()
        name.set_placeholder_text('short name, e.g. adc-2027')
        name_hint = Gtk.Label(label=PROJECT_NAME_HINT, xalign=0)
        name_hint.get_style_context().add_class('dim-label')
        name_hint.set_line_wrap(True)
        title = Gtk.Entry()
        title.set_placeholder_text('e.g. "Low-power ADC"')
        analog = Gtk.CheckButton(label='Analog design (Virtuoso schematics and layout)')
        digital = Gtk.CheckButton(label='Digital design (Verilog, simulation, synthesis)')
        analog.set_active(True)
        digital.set_active(True)
        root = os.environ.get('FORGE_PROJECTS_ROOT') or os.path.expanduser('~/projects')
        folder = Gtk.Entry()
        folder.set_text(root + '/')
        name.connect('changed', lambda e: folder.set_text(os.path.join(root, e.get_text())))
        remote = Gtk.Entry()
        remote.set_placeholder_text('optional: git@github.com:Forge-NU/NAME.git')
        for i, (text, w) in enumerate((('Name', name), ('', name_hint), ('Title', title), ('', analog),
                                       ('', digital), ('Folder', folder),
                                       ('GitHub address', remote))):
            grid.attach(label(text), 0, i, 1, 1)
            w.set_hexpand(True)
            grid.attach(w, 1, i, 1, 1)
        area.pack_start(grid, False, False, 0)
        dlg.set_default_size(620, -1)
        dlg.show_all()
        if SELFTEST['on']:
            return dlg
        while True:
            resp = dlg.run()
            if resp != Gtk.ResponseType.OK:
                dlg.destroy()
                return
            n = name.get_text().strip()
            if not PROJECT_NAME_RE.match(n):
                self.info('Check the name', PROJECT_NAME_HINT + '.')
                continue
            if not (analog.get_active() or digital.get_active()):
                self.info('Choose an area', 'Tick analog, digital or both.')
                continue
            break
        d = folder.get_text().strip()
        args = ['new-project', n, '--dir', d]
        if title.get_text().strip():
            args += ['--title', title.get_text().strip()]
        if analog.get_active():
            args.append('--analog')
        if digital.get_active():
            args.append('--digital')
        if remote.get_text().strip():
            args += ['--remote', remote.get_text().strip()]
        dlg.destroy()

        def created(rc, err):
            self.report('New project %s' % n, rc, err)
            if rc == 0:
                self.panel.run(self.forge.argv(['setup'], d), 'Set up %s' % n, d,
                               lambda rc2, err2: (self.report('Set up %s' % n, rc2, err2),
                                                  self.refresh_projects()))
        self.panel.run(self.forge.argv(args), 'New project %s' % n, None, created)

    def refresh_all(self):
        self.refresh_projects(fetch=True)
        page = self.notebook.get_nth_page(self.notebook.get_current_page())
        if page is not self.help_page and hasattr(page, 'refresh'):
            page.refresh()

    def close_from_key(self):
        if not self.on_close():
            self.destroy()

    def on_close(self, *_):
        if self.panel.busy() and not self.confirm(
                'A task is still running', 'Closing the Hub stops the task in the panel. '
                'Tools you started (Virtuoso and others) keep running.', 'Close anyway'):
            return True
        return False


# ----------------------------------------------------------------- selftest

def shot(widget, path):
    """Save a PNG of a toplevel by drawing it into an image (works on any X
    server, and never captures other windows of a real desktop)."""
    import cairo
    alloc = widget.get_allocation()
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, max(1, alloc.width), max(1, alloc.height))
    cr = cairo.Context(surf)
    cr.set_source_rgb(1, 1, 1)
    cr.paint()
    widget.draw(cr)
    surf.write_to_png(path)
    print('screenshot: %s' % path)


def selftest(hub, shots):
    """Show every tab and the main dialogs, save screenshots, then quit."""
    os.makedirs(shots, exist_ok=True)
    steps = []

    def tab(i, name):
        def go():
            hub.notebook.set_current_page(i)
            if name == 'tasks':
                # Select the first real task so its form shows.
                for row in hub.tasks_page.list.get_children():
                    if getattr(row, 'task', None):
                        hub.tasks_page.list.select_row(row)
                        break
            if name == 'cells':
                hub.cells_page.view.get_selection().select_path(Gtk.TreePath(0))
            if name == 'sync':
                hub.sync_page.view.get_selection().select_path(Gtk.TreePath(0))
            if name == 'files':
                hub.files_page.view.expand_all()
        steps.append((go, 900))
        path = os.path.join(shots, '%02d-%s.png' % (i + 1, name))
        steps.append((lambda: shot(hub, path), 100))

    for i, pg in enumerate(hub.pages):
        tab(i, re.sub(r'\W+', '-', pg.title.lower()).strip('-'))

    def run_task():
        hub.notebook.set_current_page(hub.pages.index(hub.tasks_page))
        for row in hub.tasks_page.list.get_children():
            t = getattr(row, 'task', None)
            if t and t.get('id') == 'doctor':
                hub.tasks_page.list.select_row(row)
                hub.tasks_page.run_task(t)
                return
        hub.panel.run(hub.forge.argv(['version']), 'version')
    steps.append((run_task, 2500))
    steps.append((lambda: shot(hub, os.path.join(shots, '07-task-output.png')), 100))

    def shell_on():
        hub.panel.shell_btn.set_active(True)
    steps.append((shell_on, 1500))
    steps.append((lambda: shot(hub, os.path.join(shots, '08-terminal.png')), 100))
    steps.append((lambda: hub.panel.shell_btn.set_active(False), 200))

    dialogs = {}

    def dialog(name, make):
        def open_():
            dialogs[name] = make()
        steps.append((open_, 1200))
        steps.append((lambda: (shot(dialogs[name],
                                    os.path.join(shots, '%s.png' % name)),
                               dialogs[name].destroy()), 200))
    dialog('09-join', hub.join)
    dialog('10-new-project', hub.new_project)
    dialog('11-share', lambda: hub.make_share_dialog(hub.project,
                                                     hub.sync_page.status or {}))
    dialog('12-history', lambda: hub.show_history(hub.project, None))
    dialog('13-edit-cell', lambda: (lambda d: (d.show_all(), d)[1])(
        hub.make_cell_picker(hub.project)))

    def conflict_dialog():
        pending = (hub.sync_page.status or {}).get('pending_conflicts') or \
            [{'kind': 'cell', 'path': 'analog/libs/MyLib/X', 'lib': 'MyLib', 'cell': 'X'}]
        return hub.make_conflict_dialog(pending[0], len(pending))
    dialog('15-conflict', lambda: (lambda d: (d.show_all(), d)[1])(conflict_dialog()))

    def conflict_flow():
        # What happens after "Get latest" exits 1: the Hub reads
        # pending_conflicts and asks about the first one.
        if hub.project:
            SELFTEST['expect_conflict'] = bool((hub.sync_page.status or {}).get(
                'pending_conflicts'))
            hub.check_conflicts(hub.project.get('checkout'), 'Get latest', 1, 'conflict')
    steps.append((conflict_flow, 2500))

    def second_project():
        rows = [r for r in hub.plist.get_children() if getattr(r, 'project', None)]
        if len(rows) > 1:
            hub.plist.select_row(rows[1])
        hub.notebook.set_current_page(0)
    steps.append((second_project, 1800))
    steps.append((lambda: shot(hub, os.path.join(shots, '14-second-project.png')),
                  100))

    def check():
        # The fake project must have rendered real data on every tab.
        problems = []
        if not hub.projects:
            problems.append('no projects listed')
        if not hub.tasks_page.tasks:
            problems.append('no tasks')
        if SELFTEST.get('expect_conflict') and not SELFTEST.get('conflicts'):
            problems.append('conflicts were pending but no conflict dialog was offered')
        if hub.sync_page.status is None and hub.project and \
                hub.project.get('checkout') == hub.projects[0].get('checkout'):
            pass
        SELFTEST['errors'].extend(problems)
    steps.append((check, 10))

    def run_steps():
        if not steps:
            Gtk.main_quit()
            return False
        fn, delay = steps.pop(0)
        try:
            fn()
        except Exception:
            traceback.print_exc()
            SELFTEST['errors'].append(traceback.format_exc())
        GLib.timeout_add(delay, run_steps)
        return False
    GLib.timeout_add(3000, run_steps)


def main(argv):
    shots = None
    if '--selftest' in argv:
        SELFTEST['on'] = True
        shots = argv[argv.index('--shots') + 1] if '--shots' in argv else \
            os.path.join(tempfile.gettempdir(), 'forge-hub-shots')
    elif '--help' in argv or '-h' in argv:
        print(__doc__ or 'forge gui: the Forge Silicon Design Hub')
        return 0
    if Gdk.Display.get_default() is None:
        sys.stderr.write('forge: the Hub needs a graphical desktop session (no display).\n')
        return 1
    GLib.set_prgname('forge-silicon')
    GLib.set_application_name(APP_TITLE)
    hub = Hub()
    hub.connect('destroy', lambda *_: Gtk.main_quit())
    hub.show_all()
    if shots:
        selftest(hub, shots)
    Gtk.main()
    if SELFTEST['on']:
        if SELFTEST['errors']:
            sys.stderr.write('selftest: %d problem(s):\n%s\n' % (
                len(SELFTEST['errors']), '\n'.join(SELFTEST['errors'])))
            return 1
        print('selftest: OK')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
