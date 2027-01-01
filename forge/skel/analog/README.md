# Analog: shared Virtuoso libraries

Libraries under `analog/libs/` are tracked in Git and appear in every
member's Library Manager. Libraries in your workspace
(`~/forge-work/<project>`) are private scratch space until you share them.

```
analog/
├── cds.lib                     shared libraries, paths relative to this file
├── libs/<block>/               one OpenAccess library per block, one owner
├── claims/<lib>/<cell>         who is editing which cell (written by Forge; do not edit)
└── netlists/<lib>/<cell>.scs   exported Spectre subcircuits for co-simulation
```

Your workspace's `cds.lib` includes the generated `.forge/cds.lib`, which
defines the PDK libraries and includes this folder's `cds.lib`. So every
library listed here shows up in Virtuoso for every member, in every
checkout.

Guides: [working together](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/working-together.md) (claims, sharing,
conflicts), [where things go](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/layout.md), [the PDK](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/pdk.md); also in
`~/.local/share/forge-silicon/master/docs/`.

## Editing a cell

Cells you have not claimed are read-only: Virtuoso opens them read-only.

1. **Sync > Get latest** in the Forge Silicon Design Hub.
2. **Cells > Edit a cell...**, or **Forge > Edit this cell** in Virtuoso
   (`forge cell edit LIB/CELL`). If someone else holds it, you see who.
3. Edit and save in Virtuoso.
4. **Cells > Done editing** (or **Forge > Done editing** in Virtuoso) asks
   what you changed, shares it and releases the cell
   (`forge cell done LIB/CELL --share -m "what you did"`; with no changes,
   just `forge cell done LIB/CELL`; to throw your changes away instead,
   `--discard`). To share without releasing: **Sync > Share my work...**
   (`forge sync share -m "..."`).

Save and close your cells in Virtuoso before **Get latest**: Forge refuses
to download changes to a cell you have open.

## Making a new library

1. In Library Manager, File > New > Library. Keep the default folder (your
   workspace) and attach it to the technology library `sky130_fd_pr_main`.
   Prefix the name by block (`adc_comparator`, not `test`): library names
   must be unique across the team.
2. When it is ready for the team, close its cellviews and run the task
   **Share a library with the team** (Tasks tab; in Virtuoso,
   **Forge > Share library**), or

   ```bash
   forge analog share-lib ~/forge-work/<project>/adc_comparator
   ```

   It moves the folder to `analog/libs/`, adds
   `DEFINE adc_comparator libs/adc_comparator` to `analog/cds.lib`, and
   updates your workspace `cds.lib` (keeping a `cds.lib.bak-*` copy). It
   stops if the library is open, if the name is already shared, or if the
   folder is not a Virtuoso library. `forge analog share-lib --dry-run DIR`
   shows the changes first.
3. **Sync > Share my work...** to send it. From then on, claim a cell before
   changing it.

Do not make libraries directly inside `analog/libs/` from Library Manager:
Virtuoso then writes an absolute path into your workspace `cds.lib`
instead of the relative line every member needs.

## Netlists for co-simulation

A cell used in a co-simulation bench (`integration/cosim`) is exported as a
Spectre subcircuit:

```bash
forge analog export-netlist adc_comparator comparator    # writes analog/netlists/adc_comparator/comparator.scs
```

(Tasks tab: **Export a netlist for co-simulation**; in a saved schematic in
Virtuoso, **Forge > Export netlist**.) Re-export after every
change to the cell and share the `.scs` with the library, so benches never
use a stale netlist. Cell names must be valid Verilog identifiers
(`sample_hold`, not `S&H`): benches instantiate the subcircuit by name and
connect its pins by name.

## Rules

- **One owner per library.** OpenAccess files cannot be merged; claims make
  sure only one person edits a cell at a time.
- **Unique names**, prefixed by block, for libraries and cells.
- **Commit** schematics, symbols, layouts and `maestro` setups. Cadence
  edit locks (`*.cdslck`), Virtuoso's save backups (`sch.oa-`,
  `layout.oa-`), `maestro/results` and `maestro/history` (and ADE XL's) are
  ignored by Git; simulation runs go to your workspace.
- **Never copy PDK or standard-cell libraries** in here; Forge installs them
  for every member.
- Before sharing, check: `forge analog check` (Tasks: **Check the analog
  libraries**). It checks that `cds.lib` and `libs/` agree and that no locks,
  backups or results are tracked.

Virtuoso says a cell is "locked by another process" after a VLAB session
ended without closing Virtuoso: Forge clears your own stale locks whenever it
starts Virtuoso, or run **Clear stale Virtuoso locks** (`forge clear-locks`).
