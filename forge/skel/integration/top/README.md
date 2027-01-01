# Chip top level

This folder will hold the single statement of how the chip's blocks
connect. It starts empty; add files as the design matures.

## Planned files

| File | What |
|---|---|
| `chip_top.sv` | the whole chip: wires the digital blocks and the analog blocks (as empty modules, or their exported netlists in co-simulation) together, with the pads |
| `chip.f` | filelist for `chip_top.sv` and everything below it (`-F ${FORGE_DIGITAL}/digital.f` plus the top) |
| `pinout.md` (or `.csv`) | pad order, names, direction, supply domain |
| `interfaces.md` | every analog/digital interface: signal names, direction, supply, levels, timing, and who owns each side |

The chip-level co-simulation bench (`integration/cosim/`) and the top
layout both follow `chip_top.sv`.

## Rules

- **Pins are the contract.** An analog cell's pin names and a digital
  block's port names must match where they connect. Agree on them here,
  in `interfaces.md`, before either side builds, and change them only
  together.
- **Names are unique across the chip**: modules, libraries and cells share
  namespaces in netlists and co-simulation. Prefix by block.

## Next to this folder, later

- `integration/macros/<block>/`: a block released as a hard macro after
  place and route: the OpenAccess library (Innovus
  `write_db -oa_lib_cell_view`), LEF, Liberty timing model, GDS, the
  post-route netlist, and `RELEASE.md` with the source commit, tool
  versions and the signoff results it passed. Analog blocks used inside a
  digital layout are released the same way, as LEF and Liberty from
  Abstract Generator.
- `integration/chip/`: the top-level layout library and the top-level
  DRC/LVS/extraction setup and waivers. Runs and their output stay in your
  workspace.

Which tool assembles the top (Virtuoso with digital hard macros, or Innovus
with analog abstracts) is a project decision; see
[where things go](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/layout.md#which-tool-assembles-the-top).
