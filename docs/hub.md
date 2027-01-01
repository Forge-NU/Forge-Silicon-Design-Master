# The Forge Silicon app (Forge Silicon Hub)

One window to start the Cadence tools, browse a project's files, claim and
share cells, and run the project's tasks, without typing commands. Every
button runs a `forge` command, shown below next to it, so anything you do in
the app can also be done in a terminal and the other way round.

Open it from **Activities**: type "Forge" and choose **Forge Silicon** (the
window is titled **Forge Silicon Hub**). In a terminal: `forge gui`.

## The window

- **Left column, My projects**: every project you have joined, with badges
  such as **3 new from team**, **2 unshared**, **editing 1 cell**, **open in
  Virtuoso** and **needs attention** (a conflict waits for your choice).
  Select one; the tabs then work on it. The refresh button at the top
  checks all projects again and asks GitHub for new work.
  - **Join a project...**: pick a project from the Forge project list
    (`forge catalog`, `forge join NAME`).
  - **New project...**: for project leads
    ([starting-a-project.md](starting-a-project.md)).
- **Tabs**: Launch, Files, Cells, Tasks, Sync, Help & settings (below).
  The Cells tab is hidden for projects without an analog part.
- **Bottom panel**: the output of whatever is running, and a terminal.

## Launch

Start a design tool for the selected project. The tools shown depend on the
project's areas: **Virtuoso** for analog; **Genus**, **Innovus** and
**Conformal** for digital; **SimVision** always. A tool that cannot start
(no workspace yet, program missing) is greyed out with the reason. Every
tool runs in your workspace with a log in `~/forge-work/<project>/logs/`.

**Tools you have open** lists the tools you started from the app or a
menu entry for this project (not ones started with a plain `forge launch`
in a terminal), with **View log** and **Stop** (save your work in the tool
first). **Open project folder** and **Open my workspace** show those
folders in the file browser.

Terminal: `forge tools`, `forge launch --detach virtuoso`, `forge running`,
`forge stop PID`, or simply `forge launch virtuoso` in the foreground.

## Files

The project's folders and files, in sections: **Analog libraries**,
**Digital blocks**, **Integration benches**, **Other project files** and
**My workspace** (your private runs, logs and scratch libraries). Analog
libraries are shown as cells, marked **(you are editing)** or **(being
edited by NAME)**.

- **Open** (or double-click): a text file in the editor, a folder in the
  file browser, a cell in Virtuoso.
- **Show in folder**: the containing folder in the file browser.
- **Open in Virtuoso**: starts Virtuoso with the selected cell (its
  schematic, or the view you selected); read-only unless you are editing it
  (see the Cells tab). If Virtuoso is already running for this project, the
  app tells you where to open the cell instead.
- **History**: who changed this file or cell, and when
  (`forge sync log LIB/CELL` or `forge sync log PATH`).

## Cells

Who is editing which analog cell. Cells you have not claimed are read-only
in Virtuoso.

- **Edit a cell...**: choose the cell and press **Edit this cell**. Forge
  first gets the team's latest version, then claims the cell for you
  (`forge cell edit LIB/CELL`). A cell that is already open read-only in
  Virtuoso stays read-only there; use **Forge > Edit this cell** in
  Virtuoso instead (below), or reopen it.
- **Done editing**: select your cell and press it. Write what you changed
  and press **Done editing**: your changes to the cell are shared and the
  cell is released (`forge cell done LIB/CELL --share -m NOTE`). Leave the
  note empty only if you changed nothing (`forge cell done LIB/CELL`); with
  unshared changes and no note, Forge refuses and nothing changes.
- **Release stale claim...**: free a cell someone else claimed and forgot;
  asks for a reason, which goes into the history
  (`forge cell release LIB/CELL --force --reason TEXT`).

Details: [working-together.md](working-together.md).

## Tasks

The project's common jobs, as forms: choose the task, fill in its fields
(lists are filled from the project, such as the digital blocks or analog
cells), press **Run**. Output appears in the bottom panel. The list depends
on the project's areas:

| Task | Command |
|---|---|
| Check my setup | `forge doctor [--run]` |
| Set up GitHub access | `forge github-ssh` |
| Check the analog libraries | `forge analog check` |
| Share a library with the team | `forge analog share-lib DIR` |
| Export a netlist for co-simulation | `forge analog export-netlist LIB CELL [VIEW]` |
| Clear stale Virtuoso locks | `forge clear-locks` |
| Create a new digital block | `forge digital new-block NAME` |
| Simulate a digital block | `forge digital sim BLOCK [-gui]` |
| Synthesize a digital block | `forge digital synth BLOCK` |
| Check the digital files | `forge digital check [--no-compile]` |
| Run a co-simulation bench | `forge cosim BENCH [-gui]` |

`forge tasks` lists them; tasks are defined by the files in
`forge/tasks/` of the master, so admins can add one without changing the
app.

## Sync

Your project against GitHub. A summary at the top says whether teammates
shared new work, how many of your changes are not shared yet, whether
conflicts wait for your choice, and which cells you have open for editing
in Virtuoso.

- **Get latest**: download teammates' work (`forge sync pull`). Forge
  refuses (nothing changes) if a cell you have open for editing in Virtuoso
  would be rewritten (save and close it, then try again), or if a teammate
  changed something you also changed and have not shared (share your work
  first).
- **Share my work...**: tick the changes to send, write a note, press
  **Share with the team** (`forge sync share -m NOTE [--paths ...]`). Forge
  gets the team's latest work first, then sends yours.
- **Check for new work**: ask GitHub without changing your files
  (`forge sync status --fetch`).
- **History**: everything shared, newest first (`forge sync log`).
- **Your changes that are not shared yet**: a list by cell or file, with
  **Throw away this change...** (`forge sync discard ITEM --yes`) and, when
  you select a conflict, **Keep my version** / **Keep the team's version**
  (`forge sync resolve ITEM --mine|--theirs`).

**Conflicts.** When you and a teammate both changed the same cell or file,
Forge undoes the whole update, so nothing is lost or half changed, and the
app asks about each one: **Keep mine**, **Keep theirs** or **Decide later**.
A cell is always kept whole (all its views). After **Decide later** your
files are unchanged; the conflict stays in the list above until you choose.
In a terminal, `forge sync pull` then exits with status 1, `forge sync
status --json` lists them under `pending_conflicts`, and `forge sync resolve`
settles each one.

## Help & settings

- **Check my setup**: checks your account, the project and the tools, and
  says what to fix (`forge doctor`).
- **Test each tool**: starts each tool once without windows, a few minutes
  (`forge doctor --run`).
- **Run setup again**: re-creates your workspace and installs missing
  pieces; use it after the project's settings changed (`forge setup`).
- **Set up GitHub access** (`forge github-ssh`).
- **Desktop shortcuts**: puts Forge Silicon and the project's Virtuoso on
  your desktop (`forge desktop --icons`).
- **Open the documentation**: these pages.
- **Update Forge tools**: the note next to it says whether a newer version
  exists, and the tab reads **Help & settings (update)** when one does
  (`forge update-tools --check`, then `forge update-tools`). Close your
  tools first, then close and reopen the app afterwards. Your projects are
  not changed.
- **Cell locking**: how this project locks cells (normally claim files in
  the project on GitHub; `FORGE_LOCK_BACKEND`).

The bottom line shows the tools version and where they are installed.

## The bottom panel and its terminal

Every action and task runs in the panel at the bottom, so you see its
progress live. **Stop** ends the running action (it asks first, since a
half-finished action can leave files half written), **Clear** empties the
panel. Only one action runs at a time.

**Show terminal** switches the panel to a real terminal, opened in the
selected project's workspace (or its checkout before setup), with `forge`
on the PATH. Type `forge help` there for every command. Tasks that ask
questions (such as Set up GitHub access) run in this panel too: click into
it and type your answers. **Show task output** switches back.

When a command fails, its message also appears in a dialog titled
**"<action>" did not finish**. A refusal that protects your work (for
example Get latest while a cell that would change is open for editing) is
titled **Forge stopped this to protect your work** (or **Someone else is
editing this cell** when you try to edit a teammate's cell): nothing was
changed; do what it says and try again.

## Keyboard shortcuts

**F5** or **Ctrl+R** checks all projects again and reloads the tab you are
on; **F1** opens these guides; **Ctrl+Q** or **Ctrl+W** closes the app
(tools you started keep running). **Ctrl+Page Up/Down** switches tabs.

## Menu entries and shortcuts

Written by `forge install` and `forge setup`, rebuilt by `forge desktop`:

- **Forge Silicon** in Activities: this app.
- **Virtuoso - <project title>** in Activities, one per analog project you
  joined: starts Virtuoso for that project directly
  (`forge --repo CHECKOUT launch --gui virtuoso`).
- `forge desktop --icons` also puts Forge Silicon and the selected
  project's Virtuoso entry on `~/Desktop` (if an icon shows a warning,
  right-click it and choose **Allow Launching**);
  `forge desktop --favorite` pins Forge Silicon to the dock;
  `forge desktop --remove` removes everything these commands made.

## The Forge menu in Virtuoso

Virtuoso started by Forge (from the app, a menu entry or `forge launch`)
has a **Forge** menu in the CIW and in schematic, symbol and layout
windows. Your workspace's `.cdsinit` loads your own `~/.cdsinit` first, then
this menu. Each item runs the matching `forge` command for the project and
shows the result in a dialog:

- **Edit this cell**: claims the cell in the window, then switches the open
  window to editing.
- **Done editing**: refuses while the cell has unsaved changes; asks you to
  describe the change, switches the window to read-only, then shares the
  cell and releases it.
- **Share my work**: refuses while any project cell has unsaved changes;
  asks for a note, then shares all your saved changes.
- **Get latest**: refuses while any project cell has unsaved changes; then
  gets the team's work and refreshes open cells. To settle a conflict, use
  **Open Forge Hub**, Sync tab.
- **Share library**: moves one of your private workspace libraries into the
  project; then use **Share my work**.
- **Export netlist**: writes the schematic's netlist for co-simulation
  (save the cell first).
- **Open Forge Hub**: opens this app.

## Troubleshooting

**A tool stops right after starting.** The app shows "<Tool> stopped while
starting", the last lines of its log and the log's path (in
`~/forge-work/<project>/logs/`). Common causes: no license free (try again
later; the log says `license`), the workspace is missing pieces (**Run
setup again**), or a missing library (**Check my setup** names it). From a
**Virtuoso - <project>** menu entry, the same report appears in a dialog.

**The app or a tool says it cannot open the display.** The Cadence tools
need a desktop. Use them from the VLAB desktop session, not from a plain
`ssh` login. Inside the desktop session, open the app from Activities
rather than from a terminal that was started elsewhere.

**A button says "This feature is not available yet in your Forge tools."**
Your Forge tools are older than the app expects. **Update Forge tools**, then reopen the app.

**My new project is not in the left column.** Press the refresh button at
the top of the column. A project you joined in a terminal appears after
`forge join` finishes.

**The app looks different: a series of simple dialogs.** On a computer
where the system Python lacks GTK 3 or its terminal widget (VTE 2.91),
`forge gui` falls back to the older launcher built on `zenity` dialogs:
choose a project, then a tool or an action such as **Get latest changes**,
**My changes**, **Share my work** or **Add another project** (these use the
same `forge` commands as the app). It works,
with fewer features. Set `FORGE_HUB_LEGACY=1` to choose it on purpose.

**Something else.** Run **Check my setup** (or `forge doctor`) and read the
`FAIL` and `WARN` lines; each says what to do. Then ask in your project's
channel, with the output of `forge info` and `forge doctor`.
