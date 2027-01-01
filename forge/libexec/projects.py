#!/usr/bin/env python3
"""forge list / forge catalog: your registered checkouts, and the projects
listed in the master's catalog/projects.tsv. Runs on the system Python 3.6.

  forge list [--json]      registry: project, title, checkout, workspace
  forge catalog [--json]   catalog:  name, title, url, areas, status

Called by forge/bin/forge, which exports FORGE_REGISTRY and FORGE_CATALOG.
"""
import json
import os
import sys

AREAS = ('analog', 'digital', 'integration')


def read_tsv(path, fields):
    """Rows of a tab-separated file as dicts; blank and # lines skipped."""
    rows = []
    try:
        with open(path, encoding='utf-8') as f:
            for line in f:
                line = line.rstrip('\n')
                if not line.strip() or line.lstrip().startswith('#'):
                    continue
                cols = line.split('\t')
                cols += [''] * (len(fields) - len(cols))
                rows.append(dict(zip(fields, cols)))
    except FileNotFoundError:
        pass
    return rows


def is_checkout(path):
    conf = os.path.join(path, 'forge.conf')
    if not os.path.isfile(conf):
        return False
    with open(conf, encoding='utf-8', errors='replace') as f:
        for line in f:
            s = line.strip()
            if s.startswith('export '):
                s = s[len('export '):].lstrip()
            if s.startswith('FORGE_PROJECT='):
                return len(s.split('=', 1)[1].strip('\'"')) > 0
    return False


def registry():
    rows = read_tsv(os.environ['FORGE_REGISTRY'], ('project', 'title', 'checkout', 'workspace'))
    for r in rows:
        r['exists'] = is_checkout(r['checkout'])
        r['areas'] = [a for a in AREAS if r['exists'] and os.path.isdir(os.path.join(r['checkout'], a))]
    return rows


def catalog():
    rows = read_tsv(os.environ['FORGE_CATALOG'], ('name', 'title', 'url', 'areas', 'status'))
    joined = {r['project'] for r in registry() if r['exists']}
    out = []
    for r in rows:
        if not r['name']:
            continue
        out.append({
            'name': r['name'],
            'title': r['title'] or r['name'],
            'url': r['url'],
            'areas': [a.strip() for a in r['areas'].split(',') if a.strip()],
            'status': r['status'].strip() or 'active',
            'joined': r['name'] in joined,
        })
    return out


def main(argv):
    if len(argv) < 1 or argv[0] not in ('list', 'catalog') or \
            any(a not in ('--json',) for a in argv[1:]):
        sys.stderr.write('Usage: forge list [--json] | forge catalog [--json]\n')
        return 2
    as_json = '--json' in argv[1:]
    if argv[0] == 'list':
        rows = registry()
        if as_json:
            print(json.dumps([{k: r[k] for k in ('project', 'title', 'checkout', 'workspace', 'areas', 'exists')}
                              for r in rows], indent=1))
        elif not rows:
            print('No projects set up yet. Join one: forge catalog, then forge join NAME')
        else:
            print('%-16s %-24s %s' % ('PROJECT', 'TITLE', 'CHECKOUT -> WORKSPACE'))
            for r in rows:
                flag = '' if r['exists'] else ' (checkout missing)'
                print('%-16s %-24s %s -> %s%s' % (r['project'], r['title'], r['checkout'], r['workspace'], flag))
        return 0
    rows = catalog()
    if as_json:
        print(json.dumps(rows, indent=1))
    elif not rows:
        print('The project catalog is empty (' + os.environ['FORGE_CATALOG'] + ').')
    else:
        print('%-16s %-28s %-22s %-9s %s' % ('NAME', 'TITLE', 'AREAS', 'STATUS', 'JOINED'))
        for r in rows:
            print('%-16s %-28s %-22s %-9s %s' % (r['name'], r['title'], ','.join(r['areas']),
                                                  r['status'], 'yes' if r['joined'] else ''))
        print('\nJoin one with: forge join NAME')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
