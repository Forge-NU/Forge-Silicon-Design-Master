# Where things go

The master repository, a project repository, and how a project grows from
blocks to a chip.

## The master (Forge-Silicon-Design-Master)

Installed once per person in `~/.local/share/forge-silicon/master`.

```
forge/bin/forge        the command (forge help); forge-eda starts one Cadence tool
forge/lib/             settings and project selection (common.sh), site defaults (defaults.sh),
                       filelist reader (filelist.py), cds.lib and Xvfb helpers
forge/libexec/         one script per command (gitsync.py: forge sync and forge cell)
forge/gui/             the Forge Silicon app, "Forge Silicon Hub" (hub.py)
forge/tasks/           the Tasks tab's task definitions (one JSON file each)
forge/share/           shim, icon, Git hooks, Virtuoso Forge menu (skill/forge-menu.il),
                       smoke-test inputs for forge doctor --run
forge/skel/            files copied into new projects (README, area folders, .gitignore)
forge/tests/run.sh     headless test suite
forge/VERSION          the tools version
catalog/projects.tsv   the projects members can join
vendor/pdk/            PDK archives and their license files (never modify)
install.sh             one-time install
docs/                  these pages; docs/dev/ for people changing forge/
```

## A project

Made by `forge new-project`; `analog/` and `digital/` exist only if the
project uses them, `integration/` always.
Folders marked *planned* do not exist yet: create them when their first file
is ready, following this layout.

```
<project>/
├── forge.conf                      project settings: name, title, pinned releases, FORGE_MASTER_MIN
├── README.md                       what the chip is, who owns which block
├── .gitignore, .gitattributes      tool output and locks ignored; OpenAccess files binary
├── docs/                           the project's own notes and specs
├── config/local.example.sh         copy to config/local.sh for personal settings (not committed)
├── analog/                         analog team (optional)
│   ├── cds.lib                     shared Virtuoso libraries; every workspace includes it
│   ├── libs/<block>/               one OpenAccess library per block, one owner
│   ├── claims/<lib>/<cell>         who is editing which cell (managed by forge cell)
│   └── netlists/<lib>/<cell>.scs   exported Spectre subcircuits for co-simulation
├── digital/                        digital team (optional)
│   ├── digital.f                   every block, for xrun / Genus / the chip top
│   ├── blocks/<block>/             <block>.f, rtl/, tb/, constraints/
│   └── flow/                       shared tool scripts: synth.tcl; planned pnr.tcl, sta.tcl
└── integration/                    both teams
    ├── cosim/<bench>/              block- and chip-level AMS benches (bench.f, amscf.scs, tb_<bench>.vams)
    ├── top/                        README now; planned: chip_top.sv, chip.f, pinout, interface list
    ├── macros/<block>/             planned: released hard blocks (see below)
    └── chip/                       planned: top-level OA library, signoff decks and waivers
```

Each area has a README with its rules and commands.

## Your workspace

`~/forge-work/<project>`, private, one per checkout, made by `forge setup`
(a second checkout of the same project gets `<project>-2`). Never committed.

```
cds.lib          yours: Virtuoso reads it and adds new libraries to it
.cdsinit         Virtuoso startup: a block forge setup maintains loads your
                 ~/.cdsinit, then the Forge menu; add your own SKILL below it
.forge/          generated (rerun forge setup): cds.lib with the PDK and the
                 project's analog/cds.lib, env.sh, pdk.tcl, models.scs,
                 techRuleSets, paths.json, forge.il (Forge menu settings),
                 repo (which checkout this is for)
launch.sh        starts a tool for this project (bash launch.sh virtuoso)
<your libraries> scratch Virtuoso libraries, until you share them
build/           tool runs, one fresh folder per run (newest 10 of each kind kept)
logs/            logs of tools started from the app (forge launch --detach)
```

## How the parts flow together

```
digital/blocks/<b>  --Genus-->  netlist  --Innovus-->  integration/macros/<b>  --+
                                                                                 +--> integration/chip  (top layout, DRC/LVS)
analog/libs/<b>  ------------------- layout and abstract -----------------------+
      |
      +--forge analog export-netlist--> analog/netlists --+
digital/blocks/<b> ---------------------------------------+--> integration/cosim  (AMS benches)
integration/top/chip_top.sv ------------------------------+
```

1. **Blocks.** Each team designs and verifies blocks in its own area:
   Spectre/Maestro for analog; `forge digital sim` and `forge digital synth`,
   then Conformal, for digital.
2. **Co-simulation.** As soon as an analog block and the logic that drives it
   exist, a bench in `integration/cosim` runs them together in AMS Designer,
   using the analog cell's exported netlist (`forge cosim BENCH`). Start with
   one bench per analog/digital interface, then a chip-level bench.
3. **Chip top.** `integration/top/chip_top.sv` wires the digital blocks and
   the analog blocks (as empty modules or the exported netlists) into the
   whole chip, with `chip.f` listing it all. The chip-level bench and the top
   layout both follow this file, so it is the single statement of how blocks
   connect.
4. **Hard blocks.** When a digital block is placed and routed, its owner
   releases it to `integration/macros/<block>/`:
   - the OpenAccess library from Innovus `write_db -oa_lib_cell_view`;
   - LEF, Liberty timing model, GDS and the post-route netlist;
   - `RELEASE.md` with the source commit, tool versions and the signoff
     results it passed.

   Analog blocks used inside a digital layout are released the same way, as
   LEF and Liberty from Abstract Generator.
5. **Chip.** `integration/chip` holds the top-level layout library and the
   top-level DRC/LVS/extraction setup and waivers. Runs and their output stay
   in your workspace.

## Which tool assembles the top

Decide this per project, early:

- **Analog on top.** The top is a Virtuoso layout. Digital blocks come in as
  OA hard macros from Innovus, and top-level routing is done in Virtuoso.
  Suits a chip that is mostly analog front end with modest logic. Innovus
  (DDI261) and Virtuoso IC25.1 use the same OpenAccess family, so the OA
  hand-off works directly.
- **Digital on top.** Innovus assembles the top, with analog blocks as LEF
  and Liberty abstracts. Better when the logic is the larger part of the die.

Either way `integration/top/chip_top.sv` and `integration/macros` look the
same; only the folder holding the top layout changes.

## Rules that keep this working

- **Names are unique across the chip.** Library names, Verilog modules and
  analog cells share namespaces in netlists and co-simulation. Prefix by
  block (`adc_comparator`, `spi_slave_fifo`).
- **Pins are the contract.** An analog cell's pin names and a digital
  block's port names must match where they connect. Agree on them in
  `integration/top` before both sides build, and change them only together.
- **One owner per block.** OpenAccess cannot be merged (claims enforce one
  editor per cell; see [working-together.md](working-together.md)); RTL can
  be merged, but still needs its owner's review.
- **Generated files are committed only when they are a hand-off:**
  `analog/netlists` and `integration/macros`. Everything else a tool writes
  (simulation results, synthesis runs, waveforms, logs) stays in your
  workspace's `build/` and is ignored by Git.
- **The PDK and standard cells are never copied into a project.** Every
  member's setup installs them once ([pdk.md](pdk.md)); files refer to them
  through the workspace's `.forge/pdk.tcl`, `models.scs` and `env.sh`.

## Checks

Run before sharing (also on the Tasks tab):

```bash
forge analog check      # analog/cds.lib matches analog/libs; no locks or results tracked
forge digital check     # digital.f matches blocks; block and bench filelists resolve; all RTL compiles together
```
