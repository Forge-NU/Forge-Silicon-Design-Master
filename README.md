# Forge Silicon Design Master

The shared tools for every Forge Silicon chip-design project (Spring 2027
onward) on the Northeastern COE VLAB Rocky Linux 8 desktop with the Cadence
tools: the `forge` command, the Forge Silicon desktop app, setup scripts,
the project catalog, the skeleton for new projects and the SKY130 PDK.

Each project lives in its own repository (`Forge-NU/<project>`) holding
design data only. A project can be analog only, digital only, or both. One
person can work on several projects, or several checkouts of one project,
at once.

> Status: 0.1.0-dev. See [docs/dev/status.md](docs/dev/status.md) for what is
> verified and what is not; [docs/dev/interfaces.md](docs/dev/interfaces.md)
> is the contract between the command line, the app and the Virtuoso menu.

## Install (every member, once)

On a VLAB desktop, open a terminal and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/Forge-NU/Forge-Silicon-Design-Master/main/install.sh | bash
```

This clones this repository into `~/.local/share/forge-silicon/master` and
runs `forge install`: the `forge` command in `~/.local/bin`, the
**Forge Silicon Design Hub** in Activities, and private copies of Motif and Xvfb,
which the Cadence tools need on Rocky 8. Get newer tools later with
**Update Forge tools** (app, **Help & settings** tab), or
`forge update-tools`.

## Join a project (every member, once per project)

First set up GitHub access once (app: **Help & settings > Set up GitHub
access**; terminal: `forge github-ssh`); projects are cloned and shared
over SSH. Then open **Activities**, search for **Forge Silicon Design Hub**, press
**Join a project...**, pick the project and press **Join**. Or, in a
terminal:

```bash
forge catalog              # the projects you can join
forge join myproject       # clone into ~/projects/myproject and set it up
forge launch virtuoso      # Virtuoso in your workspace ~/forge-work/myproject
forge doctor --run         # check tools, licenses and the PDK
forge help
```

## Start a new project (project lead, once)

```bash
forge new-project myproject --title "My Chip" --analog --digital \
    --remote git@github.com:Forge-NU/myproject.git
cd ~/projects/myproject && git push -u origin main
forge setup
```

Give only `--analog` or only `--digital` for a single-discipline project
(neither flag means both); add the other later with
`forge enable analog|digital`. Make the empty GitHub repository first, then
ask an admin to add a line for it to
[catalog/projects.tsv](catalog/projects.tsv) so members can join it. The
app's **New project...** button creates the project and runs setup; you
still push it and ask for the catalog line.

## Documentation

- [Getting started](docs/getting-started.md): install, GitHub access, join a project, first day
- [Working together](docs/working-together.md): claiming cells, Get latest, Share my work, conflicts
- [The Forge Silicon Design Hub](docs/hub.md): every tab, the terminal panel, the Forge menu in Virtuoso, troubleshooting
- [Several projects at once](docs/multiple-projects.md): checkouts, workspaces, which project a command uses, settings
- [Starting a project](docs/starting-a-project.md): for project leads
- [Where things go](docs/layout.md): master and project layout, from blocks to a chip
- [The PDK](docs/pdk.md): SKY130, licenses, installs, adding a version
- [Maintaining the tools](docs/maintaining.md): for admins

## How it is organized

| Where | What | Shared by |
|---|---|---|
| this repository (`~/.local/share/forge-silicon/master`) | `forge/` tools and app, `catalog/`, `vendor/pdk/`, `install.sh`, docs | everyone; only admins push |
| a project repository (`~/projects/<name>`) | `forge.conf`, `analog/`, `digital/`, `integration/`, `docs/`; areas present only if enabled | the project's members |
| `~/.local/share/forge-silicon/` | Motif, Xvfb, installed PDKs (`pdks/`), git-lfs if used | all your projects |
| `~/forge-work/<project>/` | your workspace: Virtuoso run folder, `cds.lib`, `.cdsinit` (loads your `~/.cdsinit`, then the Forge menu), scratch libraries, `build/`, `logs/` | you, one per checkout |
| `~/.config/forge-silicon/` | `projects.tsv` (your checkouts and workspaces), `master` (which tools), `config.sh` | you |
| `~/.local/bin/forge` | runs the tools in your master | you |

`forge` works out which project a command is for: `--project NAME` or
`--repo PATH` before the command, else the checkout or workspace you are in,
else your only project. `forge info` shows the choice.

## Repository layout

```
forge/bin/forge        the command (forge help)
forge/bin/forge-eda    starts one Cadence tool with the project's environment
forge/gui/hub.py       the Forge Silicon Design Hub (forge gui)
forge/lib/             settings, project selection (common.sh), site defaults (defaults.sh)
forge/libexec/         one script per command (sync and cells: gitsync.py)
forge/share/           shim, icon, Git hooks, Virtuoso Forge menu (skill/), smoke-test inputs
forge/skel/            files for new project repositories
forge/tasks/           one JSON file per task in the app's Tasks tab (forge tasks)
forge/tests/run.sh     headless test suite: bash forge/tests/run.sh
catalog/projects.tsv   the projects members can join
vendor/pdk/            SKY130 PDK archives and their license files (never modify)
install.sh             one-time per-user install
docs/
```

## Tests

`bash forge/tests/run.sh` checks the syntax of every script, then runs every
`forge/tests/test-*.sh` in a sandbox under `~/.cache` and prints a
PASS/FAIL summary. No Cadence tools, licenses, display or network are
needed: the Hub test uses a private Xvfb, and the Virtuoso menu test runs a
real headless Virtuoso when one is available and is skipped otherwise.
