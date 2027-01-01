# Internal interfaces (for people and agents changing forge/)

This is the contract between the parts of Forge Silicon Design Master: the
`forge` command line, the git/cell-locking commands, the desktop Hub and the
Virtuoso menu. The Hub and the Virtuoso menu never run tools or Git
themselves; they only call `forge` commands listed here. Change this file in
the same commit as any change to a command it describes.

## Repositories

- **Forge-Silicon-Design-Master** (public; only admins push): everything
  shared.

  ```
  forge/bin/forge        dispatcher (the only entry point)
  forge/bin/forge-eda    tool launcher
  forge/lib/             common.sh (settings, project selection), defaults.sh, ...
  forge/libexec/         one script per command
  forge/gui/hub.py       desktop Hub (Python 3.6 + GTK 3.22 + VTE 2.91, system python3)
  forge/tasks/*.json     task manifests (the Hub's Tasks tab is generated from them)
  forge/share/           shim, icons, git hooks, SKILL (Virtuoso menu), smoke files
  forge/skel/            files for new project repos (areas, README, .gitignore, .gitattributes)
  forge/tests/run.sh     headless test suite (sandboxed)
  forge/VERSION          semantic version; tags vX.Y.Z on main
  catalog/projects.tsv   the project list
  vendor/pdk/            PDK archives + their license files (never modify)
  install.sh             one-time per-user install
  docs/
  ```

- **Project repos** (one per project, `Forge-NU/<project>`): design data
  only: `forge.conf`, `analog/`, `digital/`, `integration/`, `docs/`,
  `README.md`, `.gitignore`, `.gitattributes`, `analog/claims/`,
  `config/local.example.sh` (`config/local.sh` is ignored). No `forge/`.

## Install locations

| What | Where | Variable |
|---|---|---|
| Master checkout | `~/.local/share/forge-silicon/master` (admins may use any clone) | `FORGE_MASTER` (root), `FORGE_HOME` (= `$FORGE_MASTER/forge`) |
| Path of the master in use | `~/.config/forge-silicon/master` (one line) | written by `install.sh` / `forge install` |
| Shim | `~/.local/bin/forge`: execs `$FORGE_MASTER/forge/bin/forge` | `FORGE_SHIM_DIR` |
| Registry | `~/.config/forge-silicon/projects.tsv`: `project TAB title TAB checkout TAB workspace` | `FORGE_REGISTRY`, `FORGE_CONFIG_DIR` |
| Project clones | `~/projects/<name>` by default | `FORGE_PROJECTS_ROOT` |
| Workspaces | `~/forge-work/<project>[-N]` | `FORGE_WORK_ROOT` |
| Per-user state | `~/.local/share/forge-silicon/` (Motif, Xvfb, pdks/, archives/, git-lfs) | `FORGE_EDA_STATE` |
| Desktop entries | `$XDG_DATA_HOME/applications` (`~/.local/share/applications`) | `XDG_DATA_HOME` |
| Desktop icons (`forge desktop --icons`) | `~/Desktop` | `FORGE_DESKTOP_DIR` |
| Project catalog | `$FORGE_MASTER/catalog/projects.tsv` | `FORGE_CATALOG` (tests override it) |

Tests and agents must sandbox all of `FORGE_CONFIG_DIR`, `FORGE_WORK_ROOT`,
`FORGE_SHIM_DIR`, `FORGE_PROJECTS_ROOT`, `FORGE_DESKTOP_DIR`, `XDG_DATA_HOME`
so they never touch the real user's registry, shim or menu. Reading the real
`FORGE_EDA_STATE` (Motif, Xvfb, installed PDKs) is fine.

## Project selection (forge/bin/forge + common.sh)

A project checkout is a folder with `forge.conf` setting a non-empty
`FORGE_PROJECT`. `forge` picks it, in order:

1. global options before the command: `--repo PATH` or `--project NAME`;
2. the checkout, or the workspace (`.forge/repo`), containing `$PWD`;
3. the only registered checkout.

`--repo` also accepts a workspace folder (it stands for its checkout).
`forge/bin/forge` parses these global options, sources `common.sh` (which
selects) and exports the choice as `_FORGE_SELECTED`, so every script it runs
agrees; the dispatcher itself never trusts an inherited `_FORGE_SELECTED`.
Hub, menu and scripts that run another project's command always go through
`$FORGE_HOME/bin/forge --repo CHECKOUT ...`, never a libexec script directly.

After `source common.sh`: `forge_repo` / `FORGE_REPO` is the checkout or empty;
`FORGE_HOME`, `FORGE_MASTER`, `FORGE_VERSION`, `FORGE_REGISTRY`,
`FORGE_CATALOG` are set. Commands that need one call `forge_need_repo` (dies
with the reason and the list of registered projects; `forge_need_project` is
an alias); `forge_need_workspace` and `forge_need_area AREA` imply it. Other
helpers: `forge_is_checkout DIR`, `forge_registry_lookup FIELD VALUE`,
`forge_install_shim`, `forge_record_master`, `forge_install_git_hooks`
(sets `core.hooksPath` to `$FORGE_HOME/share/git-hooks` when that folder
exists; `forge setup` calls it). The dispatcher calls `forge_need_repo` for
`setup`, `enable`, `launch`, `analog`, `digital`, `cosim`.
Commands that do not need a project: `help`, `version`,
`list`, `catalog`, `join`, `new-project`, `install`, `update-tools`, `gui`,
`desktop`, `info`, `eda`, `clear-locks`, `github-ssh` (skips the remote
switch), `doctor` (account checks only when no project).

## Exit codes and messages (all commands)

- `0` success, `1` error, `2` usage error, `3` **refused by a guard** (for
  example Virtuoso has cells open, or a cell is not claimed by you).
- Human-readable messages go to stderr, written for a non-terminal user (the
  Hub shows stderr in a dialog when the exit code is not 0). No stack traces.
- `--json` output goes to stdout, UTF-8, one JSON document, nothing else on
  stdout. Keys below are required; extra keys are allowed.

## Commands

### Projects and the master (restructure)

- `forge version` prints `forge/VERSION`.
- `forge list [--json]` (without `--json`: a table for people):
  `[{"project","title","checkout","workspace","areas":["analog",...],"exists":bool}]`
- `forge catalog [--json]` reads `catalog/projects.tsv`
  (`name TAB title TAB url TAB areas(comma list) TAB status(active|archived)`;
  lines starting with `#` and blank lines are ignored):
  `[{"name","title","url","areas":[...],"status","joined":bool}]`
- `forge join NAME|URL [--dir DIR] [--no-bootstrap] [--no-desktop]` clones
  (default `$FORGE_PROJECTS_ROOT/<name>`), then runs setup for it (the two
  flags are passed to setup). Clone and setup output go to stderr; stdout is
  only the checkout path. If DIR is already a clone of the same URL it is set
  up again instead.
- `forge new-project NAME [--dir DIR] [--title T] [--analog] [--digital] [--remote URL]`
  creates a new project repo from `forge/skel` in DIR (default
  `$FORGE_PROJECTS_ROOT/NAME`; must not exist or be empty; neither flag = both
  areas), `git init` on `main`, first commit, optional
  `git remote add origin URL` (does not push, does not run setup). Needs a Git
  user.name/email.
- `forge enable analog|digital` in a project.
- `forge setup` in a project: workspace, PDK, registry, git hooks.
- `forge install [--no-bootstrap] [--no-desktop]` (run by `install.sh`):
  records the master path, per-user bootstrap (Motif, Xvfb, git-lfs if
  `FORGE_LOCK_BACKEND=lfs` via `forge/libexec/bootstrap-git-lfs.sh`), shim,
  desktop entries.
- `forge/libexec/bootstrap-git-lfs.sh`: the official git-lfs release for
  linux-amd64 (version and SHA-256 pinned in the script; offline: the tarball
  in `$FORGE_EDA_STATE/archives/` or `FORGE_GIT_LFS_TARBALL=FILE`) unpacked to
  `$FORGE_EDA_STATE/git-lfs-<ver>/`, linked as `$FORGE_EDA_STATE/bin/git-lfs`.
  No root, no `git lfs install` (the user's `~/.gitconfig` is untouched).
  `common.sh` puts `$FORGE_EDA_STATE/bin` on `PATH` for every forge command
  when that folder exists. Exit 1 on a checksum mismatch (nothing installed).
- `install.sh` (master root): `curl ... | bash` clones `FORGE_MASTER_URL`
  into `FORGE_MASTER_DIR` (default `~/.local/share/forge-silicon/master`) or
  fast-forwards it, then runs `forge install "$@"`; `bash install.sh` from a
  clone uses that clone as the master.
- `forge update-tools [--check]` fast-forwards the master checkout; `--check`
  exits 0 when up to date, 10 when an update is available (prints the new
  version on stdout), 1 on errors (offline, local commits). Without `--check`
  it refuses (exit 1) over local edits.
- `forge.conf` may set `FORGE_MASTER_MIN=X.Y.Z`; every command warns (does
  not fail) when `forge/VERSION` is older.

### Sync (Git for non-terminal users)

Implemented by `forge/libexec/gitsync.py` (tests: `forge/tests/test-sync.sh`,
and end to end through the dispatcher `forge/tests/test-integration.sh`).
All sync commands work on the selected checkout (`FORGE_REPO`). Cells are
the unit: an analog change is reported as `lib/cell` (any file under
`analog/libs/<lib>/<cell>/`), not as `.oa` paths; a path inside a cell given
to `discard`/`resolve` means the whole cell. Files directly in
`analog/libs/<lib>/` (`cdsinfo.tag`, `data.dm`) are kind `file`.

- `forge sync status [--fetch] [--json]`:
  `{"branch","upstream","ahead":int,"behind":int,"behind_work":int,"dirty":bool,`
  `"changes":[{"kind":"cell"|"file","path","lib","cell","status":"modified|added|deleted|untracked|conflict"}],`
  `"open_cells":[{"lib","cell","view","host","pid"}],"in_progress":null|"merge"|"rebase","last_fetch":epoch|null,`
  `"pending_conflicts":[{"kind","path","lib","cell"}],"backend":"claims"|"lfs","fetch_error":null|text}`
  (`behind_work` = incoming commits that change anything outside
  `analog/claims`, for display; `behind` drives Get latest;
  `lib`/`cell` null for kind file; `path` of a cell is its folder;
  `open_cells` = live `.cdslck` of the user in the checkout: this host and
  the process alive, other hosts only with `FORGE_KEEP_REMOTE_LOCKS=1`; stale
  locks are ignored, not deleted; `pending_conflicts` = cells waiting for a
  `resolve` choice; a failed `--fetch` still exits 0 and sets `fetch_error`).
- `forge sync pull`: fetches; refuses (exit 3) while a cell that the pull
  would rewrite (changed on GitHub, or in your local commits when they must
  be rebased) is open in Virtuoso, or when someone else changed files you
  have unshared edits in. Fast-forwards; with local commits it rebases (clean
  tree) or merges (unshared edits present: a rebase would rewrite them). On
  a conflict it undoes everything (never leaves a rebase/merge in progress),
  records the cells in `pending_conflicts` and exits 1 with the
  `forge sync resolve` lines to run. Re-applies read-only permissions to
  cells not claimed by the user.
- `forge sync share -m MESSAGE [--paths P ...]`: refuses (exit 3) if a
  changed cell is claimed by someone else (on GitHub or locally) or open in
  Virtuoso (a live lock); commits (all changes, or only `--paths`: paths or
  `LIB/CELL`), pulls as above, pushes. On a push race it retries once. A
  refusal by the pre-push hook is exit 3 with the hook's message.
- `forge sync discard PATH|LIB/CELL --yes`: restores from HEAD and deletes
  new untracked files there (refuses while open; without `--yes` exit 2).
- `forge sync resolve LIB/CELL|PATH --mine|--theirs`: for a cell in
  `pending_conflicts`: saves the choice and runs the pull again, taking the
  whole cell folder from the chosen side; exit 0 also when other cells still
  need a choice (listed on stderr and in `pending_conflicts`). If Git is in
  the middle of a merge/rebase started outside Forge, applies the choice
  there and continues it (never aborts it). Exit 1 if the cell has no conflict.
- `forge sync log [-n N] [--json] [PATH|LIB/CELL]`:
  `[{"commit","short","author","date":epoch,"subject","cells":["lib/cell",...]}]`

### Cell locking

Backend chosen by `FORGE_LOCK_BACKEND` (environment, else `forge.conf`):
`claims` (default) or `lfs`. `claims`: one file per claimed cell,
`analog/claims/<lib>/<cell>`, content
`user=<unix user>\nname=<git user.name>\nemail=<git user.email>\nsince=<epoch>\nhost=<host>\n`,
committed and pushed to the checkout's branch by `forge cell edit` (first
push wins: the loser's push is not a fast-forward, its claim commit is
dropped, it pulls and reports the holder). A claim is yours when `user` is
your `$USER`. Cells not claimed by you are read-only on disk (`chmod a-w` on
their tracked files, not folders; cells open in Virtuoso are left until
closed); Virtuoso then opens them read-only (verified on IC25.1).
`lfs` (UNTESTED against GitHub; git-lfs from `forge install`): Git LFS locks on the same
`analog/claims/<lib>/<cell>` paths; every sync/cell command exits 1 with
"run forge install" when git-lfs is missing.

- `forge cell list [--json] [--fetch]`: `[{"lib","cell","holder","name","since":epoch,"mine":bool}]`
  (claimed cells only; `--fetch` reads GitHub's claims).
- `forge cell edit LIB/CELL`: pull, claim, push, make writable. Exit 3 with
  the holder's name if someone else holds it; exit 0 if you already hold it.
- `forge cell done LIB/CELL [--share -m MESSAGE | --discard]`: optionally
  share the cell's changes first; refuses (exit 3) with unshared changes
  unless `--share` or `--discard`, or while the cell is open in Virtuoso, or
  when someone else holds it; exit 0 with a note if nobody holds it;
  releases the claim, pushes, makes read-only.
- `forge cell release LIB/CELL --force --reason TEXT`: release someone else's
  stale claim (recorded in the commit message); exit 2 without both options.
- Git hooks in `forge/share/git-hooks` (`forge setup` points
  `core.hooksPath` at `$FORGE_HOME/share/git-hooks`): `pre-push` refuses
  pushes that change a cell claimed by someone else in the remote's tree
  (claim files themselves always pass; its message starts "Forge stopped
  this push:"); `post-checkout`/`post-merge` re-apply read-only permissions
  (skipped while a forge command runs: `FORGE_SYNC_ACTIVE=1`). They call
  `../../libexec/gitsync.py hook NAME` relative to themselves.

### Tools and tasks (Hub)

Implemented by `forge/libexec/tools.sh` (tools, launch, running, stop) and
`forge/libexec/tasks.py` (tasks, choices). Sandbox test:
`forge/tests/test-tools.sh`.

- `forge tools [--json]`: tools for the selected project's areas (Virtuoso
  for analog; Genus, Innovus, Conformal for digital; SimVision always):
  `[{"id","title","area":"analog|digital|integration|any","description","available":bool,"reason":string|null,"args":[...]}]`.
  `args` are the tool's default graphical-mode arguments (`genus` `-gui`,
  `lec` `-xl -gui`). `available` is false, with a plain-words `reason`, when
  there is no workspace yet, the program `forge-eda` would run is missing or
  not executable, or Motif (`libXm.so.4`) is missing for Virtuoso/Innovus.
  It does not check licenses (only starting the tool does).
- `forge launch --detach [--gui] TOOL [ARGS]`: starts `forge-eda TOOL ARGS`
  in the workspace in a new session (its pid is also its process-group id),
  log `<workspace>/logs/<tool>-YYYYmmdd-HHMMSS.log` (Virtuoso, unless ARGS
  has `-log`, is given that file with `-log`, since it truncates its log; the
  launcher's own output then goes to `<same>.start.log`, deleted when empty
  after the wait); with no ARGS the tool's
  default `args` from `forge tools` are used. Records
  `<workspace>/.forge/run/<pid>.json`
  `{"pid","tool","args","log","started":epoch,"checkout","proc_start"}`
  (`proc_start`: field 22 of `/proc/<pid>/stat`, to detect a reused pid).
  Waits up to `FORGE_LAUNCH_WAIT` s (default 12): a start that exits nonzero
  in that time removes the record, exits 1 and prints "<Tool> stopped while
  starting (exit N)", the last 20 log lines and the log path on stderr; an
  early exit 0 counts as success. On success the pid is the last stdout line.
  `--gui` (desktop menu entries) also shows a failure in a zenity dialog and
  sends a desktop notification on success. Plain `forge launch TOOL` (no
  `--detach`/`--gui`) runs in the foreground as before.
- `forge running [--json]`: `[{"pid","tool","log","started","args"}]` for
  records whose process is alive, yours, and has the recorded `proc_start`;
  other records are deleted. No workspace: `[]`, exit 0.
- `forge stop PID`: only a pid recorded in this workspace's run folder (else
  exit 3, "not a tool Forge started for you in this project"); sends TERM to
  its process group, KILL after `FORGE_STOP_WAIT` s (default 10); removes the
  record. Exit 2 when PID is not a number.
- `forge tasks [--json]`: one task per file `forge/tasks/*.json` (sorted by
  file name), kept when `area` is `any` or present in the checkout and every
  area in `requires` is present. Malformed files are skipped with a warning
  on stderr. Each task (optional keys filled in on output):
  `{"id","title","area":"analog|digital|integration|any","requires":[areas],"description",`
  `"command":["forge","digital","sim","{block}","{gui}"],`
  `"inputs":[{"name","label","type":"text|choice|file|bool","choices_from":null|KIND,"required":bool,"default","flag","help"}],`
  `"needs_workspace":bool,"interactive":bool,"cwd":"checkout|workspace"}`.
  `flag` is required for (and only used by) `bool` inputs; `help` is tooltip
  text. `interactive` tasks ask questions, so the Hub runs them in a terminal
  (default false). `cwd` is the folder to run the command in (default
  `checkout`; `workspace` for `clear-locks`, which scans the current folder).
- `forge choices KIND [--json]`: a JSON array of strings (one per line
  without `--json`); unknown KIND exits 2, missing folders give `[]`. KIND:
  `blocks` (folders in `digital/blocks` with `NAME.f`), `benches` (folders in
  `integration/cosim` with `bench.f`), `analog-libs` (`DEFINE` names in
  `analog/cds.lib`), `analog-cells` (`lib/cell` for each folder under
  `analog/libs/<lib>/`, for libraries defined or present), `workspace-libs`
  (absolute paths of Virtuoso library folders, with `cdsinfo.tag` or
  `data.dm`, directly in the workspace, except `.forge`, `build`, `logs`).

Command templates (how the Hub turns a task and the user's inputs into a
command line). Placeholders are whole elements of `command`; text around a
placeholder inside one element is not substituted.

1. `"{name}"` is replaced by the value of input `name`.
2. `"{name.0}"` and `"{name.1}"` are replaced by the parts of a `lib/cell`
   value split on the first `/` (library and cell).
3. For a `bool` input, the element `"{name}"` becomes the input's `flag`
   when checked and is dropped when not.
4. An optional input left empty drops its element(s). The Hub does not run a
   task while a `required` input is empty.
5. The Hub replaces the leading `"forge"` with the dispatcher plus
   `--repo CHECKOUT`, and passes the list as argv (no shell), so values never
   need quoting.

### Desktop Hub (forge/gui/hub.py)

- `forge gui` runs `libexec/hub.sh`: the Hub with `/usr/bin/python3` when it
  can load GTK 3 and VTE 2.91, else the old zenity launcher `gui.sh`
  (also with `FORGE_HUB_LEGACY=1`). `gui.sh` runs every project command as
  `$FORGE_HOME/bin/forge --repo CHECKOUT ...` (Get latest = `sync pull`, My
  changes = `sync status` + `cell list`, Share = `sync share -m`, Add project
  = `forge join` from the catalog or a URL). Non-interactive for tests:
  `gui.sh --actions CHECKOUT` (menu as `key TAB label TAB description`) and
  `gui.sh --do KEY CHECKOUT` (without a display, questions are answered by
  `FORGE_GUI_YES=1` and `FORGE_GUI_ANSWER=TEXT`).
- The Hub runs `forge/bin/forge` of its own master checkout (or
  `$FORGE_HUB_FORGE`, used by tests), always with `--repo CHECKOUT` for
  project commands. JSON queries run in threads; actions run in the VTE panel
  with stderr copied to a dialog when the exit code is not 0 (3 shows "Forge
  stopped this to protect your work"). A failing or non-JSON query shows
  "not available yet" instead of failing.
- Conflicts: when `sync pull`, `sync share`, `sync resolve`, `cell edit` or
  `cell done` exits 1, the Hub reads `pending_conflicts` from
  `sync status --json`; if any, it shows one dialog per conflicting cell or
  file ("Keep mine" / "Keep theirs" / "Decide later") and runs
  `forge --repo X sync resolve TARGET --mine|--theirs` (TARGET `lib/cell` or
  the path), re-reading `pending_conflicts` after each until none remain.
  With none it shows the command's stderr as usual. The Sync tab lists
  pending conflicts with the same two choices. Help & settings shows the
  project's lock backend (`backend` of `sync status --json`).
- Subprocesses get `GIT_TERMINAL_PROMPT=0` and, unless set,
  `GIT_SSH_COMMAND='ssh -o BatchMode=yes'`, plus `FORGE_HUB=1`.
- Files > Open in Virtuoso writes `<workspace>/.forge/hub-open.il`
  (`deOpenCellView`, mode "a" for a cell you claimed, else "r") and runs
  `forge launch --detach virtuoso -replay FILE`; when Virtuoso is already
  running for the project it only tells the user where to open the cell.
- New project runs `forge new-project ...`, then `forge --repo DIR setup`.
- Desktop entries (`forge desktop`): "Forge Silicon Design Hub" = `forge gui`
  (`StartupWMClass=forge-silicon`); "Virtuoso - <title>" =
  `forge --repo CHECKOUT launch --gui virtuoso`.
- Tests: `forge/tests/test-hub.sh` (private Xvfb, `hub.py --selftest --shots DIR`
  with `forge/tests/fake-forge.py`), `forge/tests/test-tools.sh`.

### Virtuoso menu

The workspace `.cdsinit` (written by setup) loads
`$FORGE_HOME/share/skill/forge-menu.il`, which adds a **Forge** menu to the
CIW and to schematic/layout windows: Edit this cell, Done editing, Share my
work, Get latest, Share library, Export netlist, Open Design Hub. Each item
runs the matching `forge --repo <checkout> ...` command with
`ipcBeginProcess` and shows the exit status and stderr in a dialog. After
`cell edit` succeeds it reopens the current cellview in edit mode.

Details (implemented in `forge/share/skill/forge-menu.il`, tested by
`forge/tests/test-virtuoso-menu.sh`):

- `pdk.py` (`forge setup`) writes `<workspace>/.forge/forge.il`, which sets
  `ForgeMenuRepo`, `ForgeMenuWorkspace`, `ForgeMenuForge`
  (`$FORGE_HOME/bin/forge`) and loads the menu file. The workspace `.cdsinit`
  gets a block between `; >>> forge setup` and `; <<< forge setup` that loads
  `~/.cdsinit` first (Virtuoso reads only the first `.cdsinit` it finds: the
  start folder, then home) and then `.forge/forge.il`. Text outside the block
  is the user's; a `.cdsinit` without the block is backed up and kept below it.
- Menus: CIW banner (after `ciwMenuInit`, before Help) and, through
  `deRegUserTriggers` menu triggers, `schematic`, `schematicSymbol` and
  `maskLayout` windows (IC25.1 keeps every registered trigger).
- Command line: `bash $ForgeMenuForge --repo <checkout> ARGS... </dev/null`,
  in Virtuoso's environment. One command at a time (Open Design Hub excepted).
- Edit this cell: `cell edit LIB/CELL`; on 0, switches every open cellview of
  the cell to edit mode. Done editing: refuses locally if unsaved, asks for a
  message, switches the cell to read mode (releases `.cdslck`), runs
  `cell done LIB/CELL --share -m MSG`; on non-zero, back to edit mode.
  Share my work: `sync share -m MSG` (unsaved cells refused locally; cells in
  edit mode are read-only during the command). Get latest: `sync pull`, then
  `ddUpdateLibList` and refresh of read-only cellviews; exit 1 mentioning a
  conflict points to the Hub's Sync tab. Share library: `analog share-lib
  <dir>` for the window's private workspace library, or one picked from a
  list; open cells of it are refused locally. Export netlist:
  `analog export-netlist LIB CELL schematic`. Open Design Hub: `gui`, dialog
  only on failure. Cells of libraries outside `analog/libs` are private: Edit
  and Done tell the user so and run nothing.
- Dialog wording: 0 "Done." plus output; 3 "Forge refused this, to protect
  your team's work:" plus stderr; other "It did not work (forge exit status N)."
  plus stderr.
- `FORGE_MENU_CMD` replaces `bash $ForgeMenuForge` (tests);
  `FORGE_MENU_ASSUME_DEFAULTS=1` answers every prompt with its default.
- `forge doctor` checks the home quota from `quota -w` (FAIL at 95% of the
  soft limit, WARN at 85%, WARN at 90% of the file quota);
  `FORGE_QUOTA_CMD` replaces `quota -w` (tests).
- Headless runs (doctor `--run`, tests) use a private Xvfb from
  `forge/lib/xvfb.sh` (`-displayfd`), never the user's display;
  `FORGE_TEST_DISPLAY=:N` overrides.
