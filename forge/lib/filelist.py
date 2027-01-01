#!/usr/bin/env python3
"""Read xrun-style filelists (.f) as Xcelium and Genus do.

Paths in a file read with -F are relative to that file; -f and the top file
named on the command line resolve against the current directory, as in xrun.

  filelist.py check FILE.f     report missing files and include directories
  filelist.py flatten FILE.f   print one filelist with absolute paths, for
                               tools without -F (Conformal: read design -f)
"""
import os
import re
import shlex
import sys

# Options whose next token is a path, and those whose next token is not.
PATH_OPTS = {'-v', '-y', '-incdir', '-amsconnrules'}
VALUE_OPTS = {'-top', '-define', '-timescale', '-libext', '-work', '-access',
              '-l', '-log', '-input', '-amsconnrules_args'}


def expand(token):
    return re.sub(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?',
                  lambda m: os.environ.get(m.group(1), ''), token)


def tokens(path):
    with open(path) as f:
        text = f.read()
    text = re.sub(r'/\*.*?\*/', ' ', text, flags=re.S)
    out = []
    for line in text.splitlines():
        line = re.split(r'//|(?:^|\s)#', line, maxsplit=1)[0]
        out += shlex.split(line)
    return out


def walk(path, base, seen, out):
    """Append (kind, value) entries; kind is file, dir, incdir or arg."""
    path = os.path.realpath(path)
    if path in seen:
        raise SystemExit('Filelist includes itself: ' + path)
    if not os.path.isfile(path):
        raise SystemExit('Missing filelist: ' + path)
    seen = seen | {path}
    here = os.path.dirname(path)
    toks = iter(tokens(path))
    for tok in toks:
        tok = expand(tok)
        if tok in ('-F', '-f'):
            name = expand(next(toks))
            root = here if tok == '-F' else base
            walk(os.path.join(root, name), base, seen, out)
        elif tok.startswith('+incdir+'):
            for d in filter(None, tok[len('+incdir+'):].split('+')):
                out.append(('incdir', os.path.normpath(os.path.join(here, d))))
        elif tok in PATH_OPTS:
            out.append(('arg', tok))
            out.append(('dir' if tok in ('-y', '-incdir') else 'file',
                        os.path.normpath(os.path.join(here, expand(next(toks))))))
        elif tok in VALUE_OPTS:
            out += [('arg', tok), ('arg', expand(next(toks)))]
        elif tok.startswith(('-', '+')):
            out.append(('arg', tok))
        else:
            out.append(('file', os.path.normpath(os.path.join(here, tok))))
    return out


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ('check', 'flatten'):
        raise SystemExit(__doc__.strip())
    entries = walk(sys.argv[2], os.getcwd(), frozenset(), [])
    if sys.argv[1] == 'check':
        missing = [v for k, v in entries if
                   (k == 'file' and not os.path.isfile(v)) or
                   (k in ('dir', 'incdir') and not os.path.isdir(v))]
        for m in missing:
            print('Missing: ' + m, file=sys.stderr)
        sys.exit(1 if missing else 0)
    for kind, value in entries:
        print('+incdir+' + value if kind == 'incdir' else value)


if __name__ == '__main__':
    main()
