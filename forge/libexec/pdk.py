#!/usr/bin/env python3
"""Install a pinned PDK once per user, and write a project workspace's PDK
profile. Called by "forge setup"; not usually run by hand.

  pdk.py setup --pdk ID --state DIR --workspace DIR --repo DIR [--analog]
               [--archives DIRS] [--url URL] [--with-mpw]
  pdk.py status --pdk ID --state DIR

Installed PDKs live in STATE/pdks/<archive name>, shared by every project and
checkout of this user; a project selects one by ID in forge.conf. No vendor
scripts are executed. No shared files or shell startup files are edited.
Runs on the system Python 3.6.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shlex
import shutil
import sys
import tarfile
import tempfile
import urllib.request

# A recipe pins archives by SHA-256. Add a new ID for a new PDK or version;
# never change the archives of an existing ID, since projects pin it.
RECIPES = {
    'sky130_0.1.0_scl_9T_0.1.2': {
        'archives': [
            ('sky130_release_0.1.0', '1a3846edc3552d99c289061515512116ca97f8db8fba7d365904082a54cb5bfb'),
            ('sky130_scl_9T_0.1.2', 'c28363b936f3845fb02df8ea03b7106b17ffcf28ed6accfa3e1ea9fefd3f4c71'),
        ],
        'mpw': ('sky130_die_collateral_1.1', '8464226fe231c6dfdad2a6da875cfa88451bf8e7baef4609c1eea5d03c6c21b4'),
    },
    'none': {'archives': []},
}
MARKER = '.forge-package-sha256'


def inside_home(path):
    path = Path(path).expanduser().resolve()
    home = Path.home().resolve()
    if home not in path.parents:
        raise ValueError('Path must be strictly inside your home: ' + str(path))
    # Reject paths that would be ambiguous in generated Cadence configuration.
    if any(c in str(path) for c in '\n\r"$\\'):
        raise ValueError('Use a Linux home path without quotes, dollar signs or backslashes: ' + str(path))
    ancestor = path
    while not ancestor.exists():
        ancestor = ancestor.parent
    if hasattr(os, 'getuid') and ancestor.stat().st_uid != os.getuid():
        raise ValueError('Folder must be owned by you: ' + str(ancestor))
    return path


def sha256(path):
    h = hashlib.sha256()
    with open(str(path), 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest()


def installed(root, sha):
    marker = root / MARKER
    return marker.is_file() and marker.read_text().strip() == sha


def find_archive(name, sha, dirs, url, state):
    """Return a verified archive path, downloading it if a URL is configured."""
    for d in dirs:
        candidate = Path(d).expanduser() / (name + '.tgz')
        if candidate.is_file():
            if sha256(candidate) != sha:
                raise ValueError('Checksum mismatch, not using: ' + str(candidate))
            return candidate
    if url:
        cache = state / 'archives'
        cache.mkdir(parents=True, exist_ok=True)
        dest = cache / (name + '.tgz')
        part = cache / (name + '.tgz.part')
        print('Downloading ' + name + '.tgz ...', flush=True)
        with urllib.request.urlopen(url.rstrip('/') + '/' + name + '.tgz', timeout=120) as r, part.open('wb') as out:
            shutil.copyfileobj(r, out)
        if sha256(part) != sha:
            part.unlink()
            raise ValueError('Downloaded ' + name + '.tgz has the wrong checksum; nothing installed')
        part.rename(dest)
        return dest
    raise ValueError(
        'PDK archive ' + name + '.tgz is not installed and was not found.\n'
        '  Searched: ' + (', '.join(str(d) for d in dirs) or '(no folders)') + '\n'
        '  Put the archive in one of them, or set FORGE_PDK_ARCHIVES (a folder holding it)\n'
        '  or FORGE_PDK_URL in ~/.config/forge-silicon/config.sh, then rerun forge setup.\n'
        '  See docs/pdk.md.')


def install(state, name, sha, dirs, url):
    root = state / 'pdks' / name
    if root.exists():
        if not installed(root, sha):
            raise ValueError('Existing folder is not this managed PDK installation: ' + str(root))
        return root
    archive = find_archive(name, sha, dirs, url, state)
    root.parent.mkdir(parents=True, exist_ok=True)
    print('Installing ' + name + ' into ' + str(root) + ' ...', flush=True)
    # TemporaryDirectory only removes the newly allocated staging directory.
    with tempfile.TemporaryDirectory(prefix='.stage-', dir=str(root.parent)) as td:
        stage = Path(td)
        aliases = []
        with tarfile.open(str(archive)) as tar:
            for member in tar:
                rel = PurePosixPath(member.name)
                if rel.is_absolute() or '..' in rel.parts or rel.parts[0] != name:
                    raise ValueError('Unsafe archive path: ' + member.name)
                dest = stage.joinpath(*rel.parts)
                if member.isdir():
                    dest.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    with tar.extractfile(member) as src, dest.open('xb') as out:
                        shutil.copyfileobj(src, out)
                    dest.chmod(0o700 if member.mode & 0o111 else 0o600)
                elif member.issym():
                    target = (dest.parent / member.linkname).resolve()
                    if (stage / name) not in target.parents:
                        raise ValueError('Unsafe archive link: ' + member.name)
                    aliases.append((dest, target))
                else:
                    raise ValueError('Unsupported archive member: ' + member.name)
        for dest, target in aliases:
            # Materialize internal aliases (RCXdspfINIT) for filesystem portability.
            shutil.copyfile(str(target), str(dest))
        notices = archive.parent
        package = stage / name
        for extra in ('NOTICES.txt', 'Apache-2.0.txt', 'Cadence Public License Version 1.0.pdf'):
            if (notices / extra).is_file():
                (package / 'forge-distribution-notices').mkdir(exist_ok=True)
                shutil.copyfile(str(notices / extra), str(package / 'forge-distribution-notices' / extra))
        (package / MARKER).write_text(sha + '\n')
        package.rename(root)
    return root


def write_if_changed(path, content, mode=None):
    if path.is_symlink():
        raise ValueError('Refusing to write through a link: ' + str(path))
    if not path.exists() or path.read_text() != content:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
    if mode is not None:
        path.chmod(mode)


def sky130_profile(roots, with_mpw):
    root, scl = roots['sky130_release_0.1.0'], roots['sky130_scl_9T_0.1.2']
    paths = {
        'SKY130_SCL_ROOT': scl,
        'PDK_HOME': root, 'PDKDIR': root, 'SKY130_ROOT': root,
        'PEGASUS_DRC': root / 'Sky130_DRC',
        'FORGE_SKY130_MODEL': root / 'models/sky130.lib.spice',
        'FORGE_SKY130_DRC': root / 'Sky130_DRC/sky130_rev_0.0_2.12.drc.pvl',
        'FORGE_SKY130_LVS': root / 'Sky130_LVS/sky130.lvs.v0.0_1.1.pvl',
        'FORGE_SKY130_QRC': root / 'quantus/extraction/typical/qrcTechFile',
    }
    for value in paths.values():
        if not value.exists():
            raise ValueError('Required PDK content missing: ' + str(value))
    libs = [('sky130_fd_pr_main', root / 'libs/sky130_fd_pr_main')]
    # The OpenAccess libraries sit in each collateral directory's oa/ folder.
    for lib, oa in [('sky130_scl_9T', 'sky130_scl_9T/oa/sky130_scl_9T'),
                    ('sky130_scl_9T_phyCells', 'sky130_scl_9T_tech/oa/sky130_scl_9T_phyCells')]:
        if not (scl / oa / 'cdsinfo.tag').is_file():
            raise ValueError('Missing OpenAccess library: ' + str(scl / oa))
        libs.append((lib, scl / oa))
    if with_mpw:
        libs.append(('sky130_die_collateral', roots['sky130_die_collateral_1.1'] / 'sky130_die_collateral'))

    def tcl(p):
        return '{' + str(p) + '}'
    base, tech = scl / 'sky130_scl_9T', scl / 'sky130_scl_9T_tech'
    manifest = '# Generated by forge setup: base 9T selection. Preserve vendor dont_use restrictions.\n'
    for key, value in [
            ('liberty_slow', base / 'lib/sky130_ss_1.62_125_nldm.lib.gz'),
            ('liberty_fast', base / 'lib/sky130_ff_1.98_0_nldm.lib.gz'),
            ('liberty_typical', base / 'lib/sky130_tt_1.8_25_nldm.lib.gz'),
            ('tech_lef', tech / 'lef/sky130_scl_9T.tlef'),
            ('cell_verilog', base / 'verilog/sky130_scl_9T.v'),
            ('qrc_typical', paths['FORGE_SKY130_QRC'])]:
        if not value.is_file():
            raise ValueError('Missing digital input: ' + str(value))
        is_list = key.startswith('liberty_') or key == 'cell_verilog'
        manifest += 'set ' + key + ' ' + ('[list ' + tcl(value) + ']' if is_list else tcl(value)) + '\n'
    manifest += ('set cell_lefs [list ' + tcl(base / 'lef/sky130_scl_9T.lef') + ' ' +
                 tcl(tech / 'lef/sky130_scl_9T_phyCells.lef') + ']\n'
                 'set placement_site CoreSite\nset power_net VDD\nset ground_net VSS\n'
                 'set pdk_id sky130_0.1.0_scl_9T_0.1.2\n'
                 # Innovus CCOpt does not pick these up on its own; the kit has
                 # no tap or endcap cells. Only typical RC is supplied.
                 'set cts_buffer_cells {CLKBUFX2 CLKBUFX4 CLKBUFX8}\n'
                 'set cts_inverter_cells {CLKINVX1 CLKINVX2 CLKINVX4 CLKINVX8}\n'
                 'set filler_cells {FILL64 FILL32 FILL16 FILL8 FILL4 FILL2 FILL1}\n')
    rules = (';; Generated by forge setup; vendor files remain unchanged.\n'
             'pegasusRuleSet( "sky130_forge"\n'
             '  ( DrcRules ' + json.dumps(str(paths['FORGE_SKY130_DRC'])) + ' )\n'
             '  ( LvsRules ' + json.dumps(str(paths['FORGE_SKY130_LVS'])) + ' )\n)\n'
             'ruleSet( "typical"\n  ( RcxSetupDir ' +
             json.dumps(str(root / 'quantus/extraction/typical')) + ' )\n)\n')
    model = ('simulator lang=spectre\ninclude ' + json.dumps(str(paths['FORGE_SKY130_MODEL'])) +
             ' section=tt\n')
    extra_env = {'FORGE_SKY130_CORNER': 'tt'}
    return paths, libs, {'pdk.tcl': manifest, 'techRuleSets': rules, 'models.scs': model}, extra_env


CDSINIT_BEGIN = '; >>> forge setup: generated block; rerun forge setup instead of editing it'
CDSINIT_END = '; <<< forge setup'


def skill_string(text):
    """A SKILL string literal for a path or name without quotes or backslashes."""
    if any(c in text for c in '"\\\n'):
        raise ValueError('Cannot use this in Virtuoso startup files: ' + text)
    return '"' + text + '"'


def write_cdsinit(ws, repo, project):
    """Write .forge/forge.il (the Forge menu settings) and make sure the
    workspace .cdsinit loads it. Virtuoso reads only the first .cdsinit it
    finds (the folder it starts in, then your home), so the block also loads
    ~/.cdsinit. Everything outside the marked block is the user's and is kept."""
    forge_home = Path(__file__).resolve().parent.parent
    menu = skill_string(str(forge_home / 'share/skill/forge-menu.il'))
    il = (';; Generated by forge setup for ' + project + '; rerun forge setup instead of editing.\n'
          ';; Settings for the Forge menu (forge/share/skill/forge-menu.il).\n'
          'ForgeMenuRepo = ' + skill_string(str(repo)) + '\n'
          'ForgeMenuWorkspace = ' + skill_string(str(ws)) + '\n'
          'ForgeMenuForge = ' + skill_string(str(forge_home / 'bin/forge')) + '\n'
          'ForgeMenuProject = ' + skill_string(project) + '\n'
          'when(isFile(' + menu + ') loadi(' + menu + '))\n')
    write_if_changed(ws / '.forge/forge.il', il)
    forge_il = skill_string(str(ws / '.forge/forge.il'))
    block = (CDSINIT_BEGIN + '\n'
             '; Virtuoso reads this file instead of ~/.cdsinit when started here, so\n'
             '; load that first (once), then the Forge menu.\n'
             "unless(boundp('ForgeHomeCdsinitLoaded) && ForgeHomeCdsinitLoaded\n"
             '  ForgeHomeCdsinitLoaded = t\n'
             '  when(isFile(simplifyFilename("~/.cdsinit")) loadi(simplifyFilename("~/.cdsinit"))))\n'
             'when(isFile(' + forge_il + ') loadi(' + forge_il + '))\n' +
             CDSINIT_END + '\n')
    path = ws / '.cdsinit'
    if path.is_symlink():
        raise ValueError('Refusing to write through a link: ' + str(path))
    if not path.exists():
        path.write_text('; Virtuoso startup file for your ' + project + ' workspace.\n' + block +
                        '; Your own SKILL goes below this line; forge setup keeps it.\n')
        return
    text = path.read_text()
    begin, end = text.find(CDSINIT_BEGIN), text.find(CDSINIT_END)
    if begin >= 0 and end > begin:
        stop = text.find('\n', end)
        new = text[:begin] + block + (text[stop + 1:] if stop >= 0 else '')
    else:
        # A .cdsinit the user made: keep all of it, after the Forge block.
        backup = ws / ('.cdsinit.bak-' + str(int(os.path.getmtime(str(path)))))
        shutil.copyfile(str(path), str(backup))
        new = block + text
        print('Added the Forge menu to ' + str(path) + ' (backup ' + backup.name + ')')
    if new != text:
        path.write_text(new)


def write_workspace(ws, repo, project, pdk, roots, analog, with_mpw):
    dot = ws / '.forge'
    if pdk == 'none':
        paths, libs, files, extra_env = {}, [], {}, {}
    else:
        paths, libs, files, extra_env = sky130_profile(roots, with_mpw)
    env = '# Generated by forge setup for ' + project + '; rerun forge setup instead of editing.\n'
    env += ''.join('export {}={}\n'.format(k, shlex.quote(str(v))) for k, v in paths.items())
    env += ''.join('export {}={}\n'.format(k, shlex.quote(v)) for k, v in extra_env.items())
    if 'pdk.tcl' in files:
        env += 'export FORGE_PDK_CONFIG=' + shlex.quote(str(dot / 'pdk.tcl')) + '\n'
    files['env.sh'] = env
    files['paths.json'] = json.dumps({k: str(v) for k, v in paths.items()}, indent=2) + '\n'
    files['repo'] = str(repo) + '\n'
    cds = ('-- Generated by forge setup for ' + project + ' (PDK ' + pdk + ').\n'
           '-- Rerun forge setup to refresh it; put your own libraries in ../cds.lib.\n'
           'DEFINE analogLib $CDSHOME/tools/dfII/etc/cdslib/artist/analogLib\n'
           'DEFINE basic $CDSHOME/tools/dfII/etc/cdslib/basic\n')
    cds += ''.join('DEFINE ' + lib + ' "' + str(p) + '"\n' for lib, p in libs)
    if analog:
        # The project's shared libraries, tracked in Git in this checkout.
        cds += 'SOFTINCLUDE "' + str(repo / 'analog/cds.lib') + '"\n'
    files['cds.lib'] = cds
    for name, content in files.items():
        write_if_changed(dot / name, content)

    # The cds.lib Virtuoso reads and appends new libraries to. Created once;
    # never rewritten, since it holds the user's own scratch libraries.
    include = 'SOFTINCLUDE "' + str(dot / 'cds.lib') + '"'
    top = ws / 'cds.lib'
    if not top.exists():
        top.write_text(
            '-- Virtuoso library list for your ' + project + ' workspace.\n'
            '-- The PDK and the project\'s shared libraries (analog/libs in the\n'
            '-- checkout) come from .forge/cds.lib. Libraries you create here in\n'
            '-- Library Manager are your private scratch space; share one with:\n'
            '--   forge analog share-lib ' + str(ws) + '/<LibName>\n' + include + '\n')
    elif include not in top.read_text():
        backup = ws / ('cds.lib.bak-' + str(int(os.path.getmtime(str(top)))))
        shutil.copyfile(str(top), str(backup))
        text = top.read_text()
        top.write_text(text + ('' if text.endswith('\n') else '\n') + include + '\n')
        print('Connected existing ' + str(top) + ' to .forge/cds.lib (backup ' + backup.name + ')')

    write_cdsinit(ws, repo, project)

    launch = ('#!/usr/bin/env bash\n'
              '# Start a tool for ' + project + ' from this workspace, e.g.: bash launch.sh virtuoso\n'
              'exec bash ' + shlex.quote(os.path.join(os.environ.get('FORGE_HOME', ''), 'bin/forge')) +
              ' --repo ' + shlex.quote(str(repo)) + ' launch "${@:-virtuoso}"\n')
    write_if_changed(ws / 'launch.sh', launch, 0o755)
    write_if_changed(ws / 'README.txt',
                     'Your private workspace for project ' + project + ' (checkout: ' + str(repo) + ').\n'
                     'Virtuoso runs here; tool runs go to build/, logs to logs/. Nothing here is in Git.\n'
                     'Generated: .forge/ (rerun forge setup), launch.sh. Yours: cds.lib, your libraries,\n'
                     'and .cdsinit outside its marked Forge block.\n')
    for d in ('build', 'logs'):
        (ws / d).mkdir(exist_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('action', choices=['setup', 'status'])
    parser.add_argument('--pdk', required=True)
    parser.add_argument('--state', required=True)
    parser.add_argument('--workspace')
    parser.add_argument('--repo')
    parser.add_argument('--project', default='project')
    parser.add_argument('--analog', action='store_true')
    parser.add_argument('--archives', default='')
    parser.add_argument('--url', default='')
    parser.add_argument('--with-mpw', action='store_true')
    args = parser.parse_args()
    if args.pdk not in RECIPES:
        raise ValueError('Unknown PDK ' + args.pdk + '; known: ' + ', '.join(sorted(RECIPES)))
    recipe = RECIPES[args.pdk]
    state = inside_home(args.state)
    archives = list(recipe['archives'])
    if args.with_mpw and 'mpw' in recipe:
        archives.append(recipe['mpw'])
    if args.action == 'status':
        missing = [n for n, sha in archives if not installed(state / 'pdks' / n, sha)]
        for n, sha in archives:
            print(('ok      ' if n not in missing else 'missing ') + str(state / 'pdks' / n))
        sys.exit(1 if missing else 0)
    if not (args.workspace and args.repo):
        raise ValueError('setup needs --workspace and --repo')
    ws, repo = inside_home(args.workspace), Path(args.repo).resolve()
    if ws == repo or repo in ws.parents or ws in repo.parents:
        raise ValueError('The workspace must be outside the checkout, and the checkout outside the workspace')
    dirs = [d for d in args.archives.split(':') if d]
    roots = {name: install(state, name, sha, dirs, args.url) for name, sha in archives}
    ws.mkdir(parents=True, exist_ok=True)
    write_workspace(ws, repo, args.project, args.pdk, roots, args.analog, args.with_mpw)
    print('Workspace ready: ' + str(ws))


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, tarfile.TarError) as exc:
        raise SystemExit('forge pdk: ' + str(exc))
