# Several projects at once

One person can be in several Forge projects, and can even have several
copies (checkouts) of one project. This page explains how the pieces fit
and how `forge` knows which project you mean.

## Master and project repositories

| Repository | What it holds | Who changes it |
|---|---|---|
| **Forge-Silicon-Design-Master** (this one) | the `forge` command, the Forge Silicon Design Hub, setup scripts, the project catalog, the skeleton for new projects, the PDK archives | admins (others propose changes by pull request) |
| **a project** (`Forge-NU/<project>`) | design data only: `forge.conf`, `analog/`, `digital/`, `integration/`, `docs/` | the project's members, straight to `main` |

You install the master once ([getting-started.md](getting-started.md)); it
lives in `~/.local/share/forge-silicon/master` and serves every project.
Projects never contain a copy of the tools, so one tools update
(**Help & settings > Update Forge tools**, or `forge update-tools`) reaches
all your projects.

A project can ask for a minimum tools version in its `forge.conf`
(`FORGE_MASTER_MIN=0.2.0`). With older tools, every command prints a
warning telling you to update; nothing stops working.

## Where your files are

| Where | What |
|---|---|
| `~/projects/<project>` | your checkout of a project (Git) |
| `~/forge-work/<project>` | your private workspace for that checkout: Virtuoso's run folder and `cds.lib`, scratch libraries, `build/` (tool runs), `logs/` |
| `~/.local/share/forge-silicon/` | the tools (`master/`), installed PDKs (`pdks/`), Motif, Xvfb and other helper programs: shared by all your projects |
| `~/.config/forge-silicon/projects.tsv` | the registry: one line per checkout, with its project, title, checkout and workspace |
| `~/.config/forge-silicon/config.sh` | your own settings for every project (optional) |

Each checkout has exactly one workspace, and the workspace remembers its
checkout (in `.forge/repo`). An installed PDK is shared by every project
that uses it, so the second project you join sets up in seconds.

The app's left column (**My projects**) and `forge list` show every
checkout in your registry; `forge list` also shows its workspace.

## Two checkouts of one project

Useful for trying something risky without touching your main copy. Join the
project again into another folder:

```bash
forge join myproject --dir ~/projects/myproject-try
```

Its workspace becomes `~/forge-work/myproject-2` (then `-3`, ...), so the two
copies never share a Virtuoso run folder. In the app both appear in the left
column; pick the one you want before you press anything. In a terminal, use
`--repo` to tell them apart (`--project myproject` would be ambiguous).

Claims belong to you (your login name), not to a checkout: a cell you
claimed is writable in both. Do not edit the same cell in two checkouts:
Git cannot merge the two versions, and one would be lost.

## Which project a command is for

The app always tells `forge` which project you selected. In a terminal,
`forge` picks the project in this order:

1. **What you name before the command**:
   `forge --project myproject launch virtuoso`, or
   `forge --repo ~/projects/myproject-try sync status`. `--repo` also
   accepts a workspace folder.
2. **The folder you are in**: anywhere inside a checkout, or inside its
   workspace.
3. **Your only project**, if you have exactly one.

Otherwise `forge` stops and lists your projects. `forge info` shows which
project, checkout, workspace and settings a command would use. Commands that
are not about one project (`forge catalog`, `forge join`, `forge list`,
`forge update-tools`, `forge gui`) work from anywhere.

A terminal opened from one project's Virtuoso carries that project's
environment. Forge notices when you then run a command for a different
project, and ignores the first project's PDK settings, so project A's
environment never steers project B.

## Settings and their precedence

All settings are Bash variables named `FORGE_...`. Later ones win:

| Order | File | Scope | In Git |
|---|---|---|---|
| 1 | `forge/lib/defaults.sh` in the master | COE site defaults: tool releases, license server, paths | master |
| 2 | `forge.conf` in the checkout | the project's choices (name, title, pinned tool releases, PDK, `FORGE_MASTER_MIN`) | project |
| 3 | `~/.config/forge-silicon/config.sh` | yours, for every project | no |
| 4 | `config/local.sh` in the checkout | yours, for this checkout only (copy `config/local.example.sh`) | no (ignored) |
| 5 | the environment | one command: `FORGE_VIRTUOSO_SCALE=1.25 forge launch virtuoso` | no |

The project's identity (name, checkout, workspace) is always worked out by
Forge and cannot be overridden by a setting. Never put passwords or license
files in any of these files.

Common personal settings: `FORGE_VIRTUOSO_SCALE` (Virtuoso window scale;
default 1.5),
`FORGE_PROJECTS_ROOT` (where `forge join` clones; default `~/projects`),
`FORGE_WORK_ROOT` (where workspaces go; default `~/forge-work`),
`FORGE_KEEP_REMOTE_LOCKS=1` (if you run Virtuoso on two hosts at once).
The full list with defaults is `forge/lib/defaults.sh`.

## Moving or removing a checkout

- **Avoid moving a checkout.** Its workspace and registry line point at the
  old folder. If you did move it, run `forge --repo NEWPATH setup`, which
  registers the new location (with a new workspace if the old one is still
  registered), then remove the old line from the registry as below.
- **Done with a project?** Share or throw away your changes first. There is
  no command to forget a project yet: delete the checkout and its workspace,
  remove its line from `~/.config/forge-silicon/projects.tsv`, then run
  `forge desktop` to rebuild the menu entries. `forge list` marks checkouts
  that no longer exist with "(checkout missing)".
