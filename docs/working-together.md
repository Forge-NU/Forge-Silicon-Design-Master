# Working together

How a team shares one project without losing anyone's work. Each project is
one Git repository on GitHub; everyone has their own copy (checkout) and
shares changes through GitHub. Everyone commits straight to `main`: there
are no branches and no pull requests to manage. The buttons named below are
in the Forge Silicon Design Hub ([hub.md](hub.md)) and in the **Forge** menu of
Virtuoso.

## Why analog cells need claims

Virtuoso stores schematics and layouts as OpenAccess (`.oa`) files. Git can
merge two people's edits to a Verilog file, but it cannot merge two edits to
an `.oa` file: one of them is lost. So for analog work, **one person edits a
cell at a time**, and the tools enforce it.

A **claim** says "I am editing this cell". A cell is a folder
`analog/libs/<library>/<cell>/` with all its views (schematic, symbol,
layout, maestro setup).

- Cells you have not claimed are **read-only** on your disk. Virtuoso opens
  them read-only, so you can look, simulate and copy, but not save over
  them.
- Claim a cell before changing it: **Cells > Edit a cell...** (choose the
  cell, then **Edit this cell**), or **Forge > Edit this cell** in a
  Virtuoso schematic, symbol or layout window. Forge first gets the latest
  version. If nobody holds the cell, the claim is shared with the team at
  once and the cell becomes writable for you (from the Forge menu,
  Virtuoso also reopens it for editing). If someone else holds it, you are
  told who and since when.
- When you are finished: in Virtuoso, **Forge > Done editing**. Save first
  (it refuses while there are unsaved changes); it asks you to describe
  your change, switches the window to read-only, shares your changes to the
  cell and releases the claim. In the app: select your cell on the
  **Cells** tab and press **Done editing**; describe what you changed, or
  leave the note empty if you changed nothing.
- The **Cells** tab lists every claimed cell (**Library**, **Cell**, **Being
  edited by**, **Since**).

Terminal:

```bash
forge cell list                                  # who is editing what
forge cell edit mylib/comparator                 # claim it
forge cell done mylib/comparator --share -m "Sized the input pair"
forge cell done mylib/comparator --discard       # or: throw your changes away
```

`forge cell done` without `--share` or `--discard` releases the cell only
when you have no unshared changes to it; otherwise it refuses and says so.

A new library you made in your workspace is yours until you share it (Tasks
tab, **Share a library with the team**; **Forge > Share library** in
Virtuoso; or `forge analog share-lib DIR`). That moves it into the project;
then press **Share my work** to send it. After that its cells follow the
same rules: claim a cell before changing it again.

Keep the number of conflicts low by design: give each block its own library
with one owner, and prefix library and cell names by block
(`adc_comparator`, not `test`).

## Get latest and Share my work

Both are on the **Sync** tab (and in Virtuoso's **Forge** menu as **Get
latest** and **Share my work**).

- **Get latest** downloads what teammates shared into your checkout.
  Do it at the start of every session. (**Edit a cell** gets the latest by
  itself.)
- **Share my work...** shows your changes (analog changes are listed by
  cell, not by file), lets you tick which ones to send, asks for a short
  note, then **Share with the team** uploads them. It gets the latest
  before uploading, so your work lands on top of everyone else's.
- **Check for new work** asks GitHub whether there is anything new without
  changing your files. **History** shows who shared what, and which cells
  each change touched; on the **Files** tab, **History** shows it for one
  file or cell.
- **Throw away this change...** puts a cell or file back the way it was
  last shared. Your edits to it are lost.

Terminal:

```bash
forge sync status --fetch      # what changed, what is new on GitHub, which cells are open
forge sync pull                # Get latest
forge sync share -m "Finished the comparator layout"
forge sync share -m "Fixed the testbench" --paths digital/blocks/spi/tb
forge sync log -n 20           # History
forge sync discard mylib/comparator --yes
```

### When Get latest or Share my work refuses

- **A cell you have open for editing in Virtuoso would be replaced.** Get
  latest refuses only when a teammate changed a cell you have open for
  editing. Virtuoso keeps an open cell in memory: if Git replaced the file
  underneath it, your next save would silently overwrite the teammate's
  version. Save and close that cell (or quit Virtuoso), then press **Get
  latest** again. Share my work likewise refuses to send a cell that is
  open for editing. The Sync tab lists the cells open in Virtuoso. From
  Virtuoso's **Forge** menu you only need to save: it switches your open
  cells to read-only while it works.
- **A teammate changed something you have also changed but not shared.**
  Get latest refuses. Press **Share my work** first (Forge then asks which
  version to keep, see Conflicts below), or **Throw away this change...**.
- **Someone else has claimed the cell.** Share my work refuses to send it.
  Ask the holder to press **Done editing**, then throw away your changes to
  it and claim it yourself.

When Forge refuses something to protect your work, the app says **"Forge
stopped this to protect your work"** with the reason, or **"Someone else
is editing this cell"** for a teammate's cell (the command exits with
status 3). Nothing was changed.

## Conflicts

A conflict means you and a teammate both changed the same cell or file
since you last got the latest. Get latest and Share my work never leave a
half-done merge behind: they undo the merge, so your files stay as they
were, and the app then asks about each conflicting cell or file ("You and a
teammate both changed ..."):

- **Keep mine**: your version of the whole cell (all its views) or file is
  kept; the teammate's changes to it are dropped.
- **Keep theirs**: you get the teammate's version; your changes to it are
  lost.
- **Decide later**: nothing changes. The Sync tab lists the item as
  **CONFLICT: both changed it**; select it and press **Keep my version** or
  **Keep the team's version** when you have decided.

After each choice Forge gets the latest again. If you kept your version,
press **Share my work** to send it. In Virtuoso, the **Forge** menu only
reports the conflict: choose in the app (**Forge > Open Design Hub**, Sync
tab). For analog cells a conflict should only happen when someone edited
without a claim; talk to them before choosing.

Terminal: `forge sync status` lists what waits for your choice, then
`forge sync resolve mylib/comparator --mine` or `--theirs` (a file path
works too).

### Digital and other text files

Verilog, filelists, Tcl scripts, constraints and docs are plain text, and
Git merges them normally: if you and a teammate changed different lines of
the same file, both changes are kept without any question. Only edits to
the same lines conflict, and then you keep one whole version of the file.
No claims are needed for text files, but still give each digital block one
owner and tell them before changing their block.

## Stale claims

A claim stays until its holder presses **Done editing**. If someone forgot,
is away, or left the team, ask them first. If they cannot release it, any
member can: select the cell on the **Cells** tab and press **Release stale
claim...**; it asks why ("Alex left the team; agreed in our meeting"), and
**Release it** records the reason in the project history. Anything the
holder had not shared stays only in their checkout.

Terminal: `forge cell release mylib/comparator --force --reason "Alex left the team"`.

Do not confuse claims with **Cadence edit locks** (`.cdslck` files).
Virtuoso writes those itself while a cell is open, on your disk only. When a
VLAB session ends without closing Virtuoso, they stay behind and the next
Virtuoso says a cell is "locked by another process". Forge removes your own
stale Cadence locks every time it starts Virtuoso; to do it by hand, run the
task **Clear stale Virtuoso locks** (Tasks tab) or `forge clear-locks`.

## What happens under the hood

For terminal users, and for when something looks odd.

- A claim is a small text file `analog/claims/<lib>/<cell>` holding the
  holder's login name (`user=`), Git name and email, the time and the host.
  A claim is yours when its `user=` is your login name (`$USER`), whichever
  checkout or computer you use. `forge cell edit` gets the latest, writes
  the file, commits it and pushes to `main`. If two people claim the same
  cell at once, the first push wins and the second is told who has it
  (exit status 3). `forge cell done` deletes the file, commits and pushes.
- Read-only means `chmod a-w` on the cell's files. Virtuoso then opens them
  read-only and cannot save them. Forge re-applies this after every Get
  latest and checkout.
- `forge setup` points the checkout's Git hooks (`core.hooksPath`) at the
  Forge tools. The `pre-push` hook refuses a plain `git push` that changes
  a cell someone else has claimed ("Forge stopped this push:"); the
  `post-checkout` and `post-merge` hooks re-apply read-only permissions.
  Plain `git push` and `git pull` therefore stay safe, but `forge sync`
  also checks for open cells and conflicts, which plain Git does not.
- `forge sync pull` fetches, then fast-forwards when you have no local
  commits. With local commits it rebases them onto the team's, or merges
  when you also have uncommitted changes. It refuses (exit 3) when an
  incoming change would rewrite a cell open for editing in Virtuoso or a
  file or cell with your uncommitted changes. On a conflict it undoes the
  rebase or merge, exits 1, and `forge sync status --json` lists the items
  in `pending_conflicts`; `forge sync resolve` records your choice and
  pulls again. It never leaves a rebase or merge in progress.
- `forge sync share` commits (everything, or only `--paths`), pulls as
  above and pushes; if someone pushed in between, it retries once.
- Exit status of `forge sync` and `forge cell`: 0 done, 1 error or
  conflict, 2 wrong arguments, 3 refused to protect your work.
- Everyone works on `main`. Use Git directly if you like (`git log`,
  `git diff`, `git commit`), but claim cells with `forge cell edit`, and
  never force-push.
- Lock back end: claim files are the default (`FORGE_LOCK_BACKEND=claims`).
  A Git LFS lock back end (`FORGE_LOCK_BACKEND=lfs`, with git-lfs installed
  per user by `forge install`) exists but is untested on GitHub; **Help &
  settings** shows which one a project uses. See
  [maintaining.md](maintaining.md#cell-lock-back-end).

The full command contract is [dev/interfaces.md](dev/interfaces.md).
