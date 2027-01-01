# The PDK

## What it is

Forge projects use a **Cadence-built Virtuoso PDK for SkyWater SKY130**
plus Cadence's **9-track standard-cell library**, as three archives in the
master's `vendor/pdk/`:

| Archive | What | SHA-256 |
|---|---|---|
| `sky130_release_0.1.0.tgz` | the PDK: OpenAccess device libraries and PCells, Spectre models, Pegasus DRC/LVS decks, Quantus extraction | `1a3846ed...cb5bfb` |
| `sky130_scl_9T_0.1.2.tgz` | 9T standard cells: Liberty (TT/SS/FF), LEF, Verilog, OA libraries | `c28363b9...f4c71` |
| `sky130_die_collateral_1.1.tgz` | optional MPW die collateral (only with `forge setup --with-mpw`) | `8464226f...c21b4` |

Full checksums are in the recipe in `forge/libexec/pdk.py`.

This is not the open-source SkyWater PDK (`open_pdks`); it is the kit
Cadence publishes for its own tools.

### Licenses

The archives are distributed under the **Cadence Public License Version 1.0**
(`vendor/pdk/Cadence Public License Version 1.0.pdf`); upstream SkyWater
models inside them are Apache-2.0 (`vendor/pdk/Apache-2.0.txt`);
`vendor/pdk/NOTICES.txt` reproduces the copyright lines. The license allows
redistribution only with these notices, so:

- keep the license files and `NOTICES.txt` next to the archives, in every
  copy;
- **never modify the archives** (modified files would need prominent
  modification notices, and the SHA-256 checks would reject them);
- Forge never edits installed PDK files either; everything it needs is
  generated separately in your workspace.

## Where it is installed

`forge setup` (and `forge join`, which runs it) installs the archives the
project needs, once per person, into
`~/.local/share/forge-silicon/pdks/<archive name>/`. Every project and
checkout that uses the same PDK shares that install, so only the first one
takes minutes. It looks for the archives in this order:

1. the folders in `FORGE_PDK_ARCHIVES` (colon-separated; empty by default);
2. the master's `vendor/pdk/` (normally found here);
3. `~/.local/share/forge-silicon/archives/`;
4. a download from `FORGE_PDK_URL` (`<URL>/<archive name>.tgz`, into the
   folder above), if set.

Each archive is checked against its SHA-256 before use; a mismatch is
refused, never installed. Each install keeps a copy of the license files in
its `forge-distribution-notices/` folder.

Then setup writes your workspace's PDK profile in
`~/forge-work/<project>/.forge/`:

| File | Used by |
|---|---|
| `cds.lib` | Virtuoso: defines `sky130_fd_pr_main` (devices), `sky130_scl_9T` and `sky130_scl_9T_phyCells` (standard cells), `analogLib`, `basic`, and includes the project's `analog/cds.lib` (projects with an analog area) |
| `models.scs` | Spectre: includes the SKY130 model file; include it once in a netlist, or pick `models/sky130.lib.spice` section `tt` in ADE |
| `pdk.tcl` | Genus, Innovus, Tempus, Conformal: Liberty (`liberty_slow`/`_typical`/`_fast`), LEF, cell Verilog, the typical QRC file and cell lists (`FORGE_PDK_CONFIG` points at it) |
| `techRuleSets` | Pegasus DRC and LVS deck paths (rule set `sky130_forge`); Quantus `typical` extraction setup |
| `env.sh` | every tool Forge starts: `PDK_HOME`, `FORGE_SKY130_*` paths (model, DRC, LVS, QRC, corner `tt`), `FORGE_PDK_CONFIG` |
| `paths.json` | all resolved paths, for reference |

With `FORGE_PDK=none` only `cds.lib` (without process libraries), `env.sh`
and `paths.json` are written. Rerun **Help & settings > Run setup again**
(`forge setup`) to regenerate them; your own `cds.lib` in the workspace is
kept.

### In Virtuoso

Make a new design library attached to the technology library
`sky130_fd_pr_main` (Library Manager, File > New > Library, "Attach to an
existing technology library"). Make it in your workspace, then share it with
the team when ready ([working-together.md](working-together.md)).

### Corners in the standard cells

The 9T Liberty files are TT (1.8 V, 25 C), SS (1.62 V, 125 C) and FF
(1.98 V, 0 C); time in ns, capacitance in pF; site `CoreSite`; supplies
`VDD`/`VSS`. `forge digital synth` uses the SS corner. Keep the vendor's
`dont_use` restrictions. Only typical Quantus RC is supplied.

## Selecting a PDK per project

A project chooses its PDK by recipe ID in `forge.conf`:

```bash
FORGE_PDK=sky130_0.1.0_scl_9T_0.1.2     # the default
FORGE_PDK=none                          # no PDK: workspaces without process libraries
```

`none` suits a purely digital RTL project that never synthesizes. With
`none` you set up any process libraries yourself (the generic Cadence kits
are under `FORGE_PDK_ROOT`, see `forge/lib/defaults.sh`); `forge digital
synth` and `forge cosim` need a Forge PDK profile and refuse without one.

The MPW die collateral (library `sky130_die_collateral`) is added to a
workspace only when asked: `forge setup --with-mpw`. Pass it every time you
rerun setup in that workspace; a plain `forge setup` (or **Run setup
again**) leaves it out of `.forge/cds.lib` again. It holds no seal ring or
die ID for your run; get those from the fabrication program.

## Adding a new PDK or version (admins)

Recipes live in `forge/libexec/pdk.py` (`RECIPES`). A recipe ID names a
fixed set of archives pinned by SHA-256; projects pin the ID, so:

- **never change the archives of an existing ID**; add a new ID instead
  (for example `sky130_0.2.0_scl_9T_0.1.3`);
- add the new archives to `vendor/pdk/` with their license files and
  notices, and update `NOTICES.txt`. Every archive committed stays in the
  repository's history for good and is downloaded by every install, so for
  large kits prefer `FORGE_PDK_URL` (a download location checked by SHA-256)
  over committing;
- `sky130_profile` in `pdk.py` writes the files in the table above and
  names the archives and paths of the current ID (`sky130_release_0.1.0`,
  `sky130_scl_9T_0.1.2`, `pdk_id`), and `write_workspace` calls it for every
  ID except `none`. So a new version needs `sky130_profile` taught its
  archive names, and a new PDK family a profile function of its own chosen
  in `write_workspace`;
- change `FORGE_PDK` in `forge/lib/defaults.sh` only when every active
  project should move; otherwise projects opt in through `forge.conf`;
- run `bash forge/tests/run.sh`, then set up a scratch project with the new
  ID and run `forge doctor --run` before releasing.

Moving a design to a new PDK is a port, not a switch: devices, cells and
layouts must be redone and re-verified. Never reuse old mapped netlists,
LEF, SPEF or implementation databases with a different PDK.
