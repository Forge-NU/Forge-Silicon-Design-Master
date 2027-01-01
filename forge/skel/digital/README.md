# Digital: shared RTL blocks

RTL under `digital/blocks/` is tracked in Git and read by every Cadence tool
through the same filelists, so simulation, synthesis, equivalence checking
and co-simulation always see the same sources. Tool runs go to your
workspace (`~/forge-work/<project>/build/`), never into the repository.

```
digital/
├── digital.f                  every block: one "-F blocks/<block>/<block>.f" line
├── blocks/<block>/
│   ├── <block>.f              synthesizable sources only, relative to this file
│   ├── rtl/                   <block>.sv: top module named <block>; packages, includes
│   ├── tb/                    tb.f (-F ../<block>.f plus benches), tb_<block>.sv
│   └── constraints/           <block>.sdc, read by Genus
└── flow/                      shared tool scripts (synth.tcl)
```

The block name, folder name and top module name are the same, in
`lower_case`. Module names share one namespace across the whole chip,
including analog cells exported for co-simulation, so prefix helper modules
with the block name (`spi_slave_fifo`, not `fifo`).

Guides: [working together](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/working-together.md)
(sharing, conflicts), [where things go](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/layout.md);
also in `~/.local/share/forge-silicon/master/docs/`.

## Start a block

Tasks tab: **Create a new digital block**, or

```bash
forge digital new-block spi_slave
```

This writes a registered pass-through, a self-checking testbench and a 10 ns
clock constraint, and adds the block to `digital.f`. Replace them with your
design. Add more sources to `spi_slave.f`, include directories as
`+incdir+rtl`, and another block's sources as `-F ../other/other.f`.
`forge digital new-block --dry-run NAME` shows what it would write. Nothing is committed: share it with
**Sync > Share my work...**.

## Run the tools

From the Tasks tab (**Simulate a digital block**, **Synthesize a digital
block**), or anywhere in a terminal:

```bash
forge digital sim spi_slave           # xrun; add -gui for SimVision
forge digital synth spi_slave         # Genus, 9T standard cells, slow (SS) corner
```

Each run gets a fresh folder under your workspace's `build/`; the command
prints the log path.

- `sim` passes when the log contains `FORGE_TB_PASS`, so print it only
  after your testbench's checks pass, and stop with `$fatal` on a failure.
- `synth` writes the mapped netlist, SDC, reports and a Conformal dofile.
  Finishing is not acceptance: review `check_design.rpt`, `timing.rpt` and
  `messages.rpt`. Then check equivalence from the run folder it printed:
  `forge eda lec -xl -nogui -dofile lec.do`.
- The Launch tab starts Genus, Innovus, Conformal and SimVision
  interactively in your workspace.

## Use the shared files from any tool

Every tool Forge starts gets these variables:

| Variable | Path |
|---|---|
| `FORGE_REPO` | your checkout |
| `FORGE_DIGITAL` | its `digital/` |
| `FORGE_ANALOG` | its `analog/` (if the project has one) |
| `FORGE_INTEGRATION` | its `integration/` |
| `FORGE_WORKSPACE` | your workspace |
| `FORGE_HOME` | the Forge tools' `forge/` folder |
| `FORGE_PDK_CONFIG` | the workspace's `.forge/pdk.tcl` (if the project has a PDK) |

- Xcelium: `xrun -F $FORGE_DIGITAL/blocks/<block>/<block>.f`, or
  `-F $FORGE_DIGITAL/digital.f` for every block. Filelists may use
  `${FORGE_DIGITAL}` themselves.
- Genus: `read_hdl -language sv -F $env(FORGE_DIGITAL)/blocks/<block>/<block>.f`,
  or the file list `flow/synth.tcl` builds. Pass files rather than `-F`
  when you will run `write_do_lec`, because Conformal cannot read that
  dofile's `.f` entry.
- Conformal and tools without `-F`: flatten the filelist to absolute paths
  with `python3 $FORGE_HOME/lib/filelist.py flatten <file.f> > flat.f`, then
  `read design -sv -golden -file flat.f`.
- Innovus and Tempus read the mapped netlist and SDC from a synthesis run.
  The standard-cell Liberty, LEF and cell lists are in `$FORGE_PDK_CONFIG`
  (`source $env(FORGE_PDK_CONFIG)` in Tcl).

## Before you share

```bash
forge digital check
```

(Tasks: **Check the digital files**.) It checks that `digital.f` and
`blocks/` agree, that every path in the block and co-simulation filelists
exists, and that all blocks compile together with xrun, which catches
duplicate module names (`--no-compile` skips that last step).

RTL is plain text, so Git merges teammates' edits to different lines
automatically; no claims are needed. Still give each block one owner and
tell them before changing their block. Keep generated netlists, waveforms
and reports out of `digital/`; released hard blocks go to
`integration/macros/` (see `integration/top/README.md`).
