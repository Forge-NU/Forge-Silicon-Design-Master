#!/usr/bin/python3
# A stand-in "forge" for the Hub selftest (forge/tests/test-hub.sh): answers
# every command of docs/dev/interfaces.md with canned, contract-shaped JSON so
# all Hub tabs render with realistic data, without Git, GitHub or Cadence.
#
#   fake-forge.py make-fake-project ROOT   build the fake checkouts under ROOT
#   FORGE_HUB_FAKE_ROOT=ROOT FORGE_HUB_FORGE=fake-forge.py hub.py --selftest
#
# tasks and choices use the real forge/libexec/tasks.py on the fake checkout,
# so the real manifests are what the Tasks tab shows.
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FORGE_HOME = os.path.dirname(HERE)
ROOT = os.environ.get('FORGE_HUB_FAKE_ROOT', '/nonexistent')
NOW = int(time.time())


def projects():
    return [
        {'project': 'adc27', 'title': 'Low-power ADC', 'areas': ['analog', 'digital', 'integration'],
         'checkout': os.path.join(ROOT, 'projects', 'adc27'),
         'workspace': os.path.join(ROOT, 'work', 'adc27'), 'exists': True},
        {'project': 'riscv-soc', 'title': 'RISC-V SoC', 'areas': ['digital', 'integration'],
         'checkout': os.path.join(ROOT, 'projects', 'riscv-soc'),
         'workspace': os.path.join(ROOT, 'work', 'riscv-soc'), 'exists': True},
        {'project': 'old-lab', 'title': 'Old lab', 'areas': ['analog'],
         'checkout': os.path.join(ROOT, 'projects', 'old-lab'),
         'workspace': os.path.join(ROOT, 'work', 'old-lab'), 'exists': False},
    ]


def write(path, text=''):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(text)


def make_fake_project(root):
    a = os.path.join(root, 'projects', 'adc27')
    write(os.path.join(a, 'forge.conf'), 'FORGE_PROJECT=adc27\nFORGE_TITLE="Low-power ADC"\n')
    write(os.path.join(a, 'README.md'), '# Low-power ADC\n')
    write(os.path.join(a, 'docs', 'notes.md'), 'notes\n')
    write(os.path.join(a, 'analog', 'cds.lib'), 'DEFINE adc_core libs/adc_core\nDEFINE bias libs/bias\n')
    for lib, cells in (('adc_core', ('comparator', 'sar_logic', 'cdac')), ('bias', ('bgr',))):
        write(os.path.join(a, 'analog', 'libs', lib, 'cdsinfo.tag'), 'CDSLIBRARY\n')
        for c in cells:
            for v in ('schematic', 'symbol', 'layout'):
                write(os.path.join(a, 'analog', 'libs', lib, c, v, 'master.tag'), '-- Master.tag File, Rev:1.0\n')
    write(os.path.join(a, 'analog', 'netlists', 'adc_core', 'comparator.scs'), 'subckt comparator\n')
    for b in ('sar_ctrl', 'spi_slave'):
        write(os.path.join(a, 'digital', 'blocks', b, b + '.f'), 'rtl/%s.sv\n' % b)
        write(os.path.join(a, 'digital', 'blocks', b, 'rtl', b + '.sv'), 'module %s; endmodule\n' % b)
        write(os.path.join(a, 'digital', 'blocks', b, 'tb', 'tb.f'), '')
    write(os.path.join(a, 'digital', 'digital.f'), '-F blocks/sar_ctrl/sar_ctrl.f\n')
    write(os.path.join(a, 'digital', 'flow', 'synth.tcl'), '# synth\n')
    write(os.path.join(a, 'integration', 'cosim', 'adc_top', 'bench.f'), '')
    w = os.path.join(root, 'work', 'adc27')
    write(os.path.join(w, 'cds.lib'), '')
    write(os.path.join(w, 'scratch_lib', 'cdsinfo.tag'), 'CDSLIBRARY\n')
    write(os.path.join(w, 'logs', 'virtuoso-20261221.log'), 'log\n')
    r = os.path.join(root, 'projects', 'riscv-soc')
    write(os.path.join(r, 'forge.conf'), 'FORGE_PROJECT=riscv-soc\n')
    write(os.path.join(r, 'digital', 'blocks', 'core', 'core.f'), 'rtl/core.sv\n')
    write(os.path.join(r, 'integration', 'top', 'README.md'), '')
    os.makedirs(os.path.join(root, 'work', 'riscv-soc'), exist_ok=True)


def project_for(repo):
    for p in projects():
        if p['checkout'] == repo:
            return p
    return projects()[0]


def out(data):
    sys.stdout.write(json.dumps(data, indent=1) + '\n')


def main(argv):
    repo = None
    while argv and argv[0] in ('--repo', '--project'):
        repo = argv[1]
        argv = argv[2:]
    if not argv:
        sys.stderr.write('usage: forge COMMAND\n')
        return 2
    cmd, args = argv[0], argv[1:]
    p = project_for(repo)
    analog = 'analog' in p['areas']
    if cmd == 'make-fake-project':
        make_fake_project(args[0])
        return 0
    if cmd == 'version':
        print('0.2.0')
    elif cmd == 'list':
        out(projects())
    elif cmd == 'catalog':
        out([{'name': 'adc27', 'title': 'Low-power ADC', 'url': 'git@github.com:Forge-NU/adc27.git',
              'areas': ['analog', 'digital'], 'status': 'active', 'joined': True},
             {'name': 'riscv-soc', 'title': 'RISC-V SoC', 'url': 'git@github.com:Forge-NU/riscv-soc.git',
              'areas': ['digital'], 'status': 'active', 'joined': True},
             {'name': 'pll-2027', 'title': 'Fractional-N PLL', 'url': 'git@github.com:Forge-NU/pll-2027.git',
              'areas': ['analog'], 'status': 'active', 'joined': False},
             {'name': 'sky130-fl26', 'title': 'FL26 tape-out', 'url': 'git@github.com:Forge-NU/Silicon-Design-FL26.git',
              'areas': ['analog', 'digital'], 'status': 'archived', 'joined': False}])
    elif cmd == 'sync' and args and args[0] == 'status':
        changes = []
        if analog:
            changes = [
                {'kind': 'cell', 'path': 'analog/libs/adc_core/comparator', 'lib': 'adc_core',
                 'cell': 'comparator', 'status': 'modified'},
                {'kind': 'file', 'path': 'digital/blocks/sar_ctrl/rtl/sar_ctrl.sv', 'lib': None,
                 'cell': None, 'status': 'modified'},
                {'kind': 'file', 'path': 'docs/notes.md', 'lib': None, 'cell': None,
                 'status': 'untracked'}]
        out({'branch': 'main', 'upstream': 'origin/main', 'ahead': 0,
             'behind': 2 if analog else 0, 'dirty': bool(changes), 'changes': changes,
             'open_cells': [{'lib': 'adc_core', 'cell': 'comparator', 'view': 'schematic',
                             'host': 'rocky8-03', 'pid': 4242}] if analog else [],
             'in_progress': None, 'last_fetch': NOW - 300,
             'pending_conflicts': [
                 {'kind': 'cell', 'path': 'analog/libs/bias/bgr', 'lib': 'bias', 'cell': 'bgr'},
                 {'kind': 'file', 'path': 'digital/digital.f', 'lib': None, 'cell': None},
             ] if analog else [],
             'backend': 'claims', 'fetch_error': None})
    elif cmd == 'sync' and args and args[0] == 'log':
        out([{'commit': 'a' * 40, 'short': 'aaaaaaa', 'author': 'Dana Lee', 'date': NOW - 3600,
              'subject': 'Size the comparator input pair', 'cells': ['adc_core/comparator']},
             {'commit': 'b' * 40, 'short': 'bbbbbbb', 'author': 'Sam Ortiz', 'date': NOW - 86400 * 2,
              'subject': 'Add SPI slave block', 'cells': []}])
    elif cmd == 'sync':
        print('Done (fake).')
    elif cmd == 'cell' and args and args[0] == 'list':
        out([{'lib': 'adc_core', 'cell': 'comparator', 'holder': os.environ.get('USER', 'me'),
              'name': 'Me', 'since': NOW - 5400, 'mine': True},
             {'lib': 'bias', 'cell': 'bgr', 'holder': 'dlee', 'name': 'Dana Lee',
              'since': NOW - 86400 * 9, 'mine': False}] if analog else [])
    elif cmd == 'cell':
        print('Done (fake).')
    elif cmd == 'tools':
        tools = []
        if analog:
            tools.append({'id': 'virtuoso', 'title': 'Virtuoso', 'area': 'analog',
                          'description': 'Schematics, layout and ADE simulation (opens in about a minute)',
                          'available': True, 'reason': None, 'args': []})
        if 'digital' in p['areas']:
            tools += [{'id': 'genus', 'title': 'Genus', 'area': 'digital',
                       'description': 'Logic synthesis, graphical mode', 'available': True,
                       'reason': None, 'args': ['-gui']},
                      {'id': 'innovus', 'title': 'Innovus', 'area': 'digital',
                       'description': 'Place and route', 'available': False,
                       'reason': 'Motif is missing; run setup again', 'args': []},
                      {'id': 'lec', 'title': 'Conformal', 'area': 'digital',
                       'description': 'Equivalence checking, graphical mode', 'available': True,
                       'reason': None, 'args': ['-xl', '-gui']}]
        tools.append({'id': 'simvision', 'title': 'SimVision', 'area': 'any',
                      'description': 'Waveform viewer for simulation results', 'available': True,
                      'reason': None, 'args': []})
        out(tools)
    elif cmd == 'running':
        out([{'pid': 31337, 'tool': 'virtuoso', 'log': os.path.join(p['workspace'], 'logs',
                                                                     'virtuoso-20261221.log'),
              'started': NOW - 1500, 'args': []}] if analog else [])
    elif cmd in ('tasks', 'choices'):
        env = dict(os.environ, FORGE_REPO=p['checkout'], FORGE_WORKSPACE=p['workspace'],
                   FORGE_HOME=FORGE_HOME)
        return subprocess.call([sys.executable, os.path.join(FORGE_HOME, 'libexec', 'tasks.py'),
                                cmd] + args, env=env)
    elif cmd == 'update-tools' and '--check' in args:
        print('0.3.0')
        return 10
    elif cmd == 'doctor':
        for line in ('ok   Cadence license server answers', 'ok   Motif installed',
                     'ok   workspace %s' % p['workspace'], 'WARN Xvfb not found (fake)'):
            print(line)
            time.sleep(0.1)
        sys.stderr.write('forge: 1 warning (fake doctor)\n')
        return 0
    elif cmd in ('launch', 'stop', 'join', 'new-project', 'setup', 'github-ssh', 'desktop',
                 'update-tools', 'analog', 'digital', 'cosim', 'clear-locks'):
        print('fake forge: %s %s' % (cmd, ' '.join(args)))
        if cmd == 'launch':
            print('31338')
    else:
        sys.stderr.write('forge: unknown command: %s\n' % cmd)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
