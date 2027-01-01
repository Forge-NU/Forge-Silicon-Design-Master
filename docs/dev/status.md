# Status: what is verified

Forge tools 0.1.0-dev. Keep this page current when you verify (or break)
something; `bash forge/tests/run.sh` must pass before every push.

## Verified on COE VLAB (Rocky Linux 8, Cadence IC25.1 / DDI 26.1 / Xcelium 26.03)

- **Test suite** (`forge/tests/run.sh`): projects, sync and claims with two
  members against a local bare repository, end-to-end integration, the
  launcher, stale locks, tools and tasks, the Hub selftest on a private Xvfb,
  and the Virtuoso Forge menu in a headless Virtuoso.
- **Real tools from a project workspace**: `forge doctor --run` (Spectre,
  Xcelium, Genus, Innovus, Virtuoso library check); `forge digital sim` and
  `synth` (Genus, sky130 9T), Conformal LEC on the generated dofile;
  `forge analog share-lib` and `export-netlist`; an AMS co-simulation bench.
- **Virtuoso Forge menu against the real commands**: a cell opens read-only;
  Edit this cell claims it and reopens it for editing; a saved change is
  shared by Done editing (read-only again); Get latest; Export netlist (after
  Check and Save); Share library moves a workspace library into the project
  and Virtuoso finds it there; Share my work.
- **The Hub on a real VLAB desktop**: join a project from the catalog, start
  Virtuoso and SimVision, Get latest, claim a cell, edit and share it.
- **Teammate scenarios with two people**: a cell claimed by someone else is
  shown in Cells and Files, cannot be claimed, stays read-only, and a plain
  `git push` of an edit to it is refused by the pre-push hook; both changing
  one file gives a conflict with Keep mine / Keep theirs; Get latest is
  refused while a cell that would change is open in Virtuoso.

## Not verified yet

- **Git LFS lock back end** (`FORGE_LOCK_BACKEND=lfs`): needs a GitHub
  repository and two accounts; whether GitHub accepts locks on paths not
  stored in LFS is unknown. Claims (the default) are what is tested.
- **First-time install** on a fresh account from GitHub
  (`curl ... install.sh | bash`), including the Motif/Xvfb downloads.
- **`forge github-ssh`** inside the Hub's terminal panel.
- **Layout windows** with the Forge menu (same trigger as schematics; only
  schematic and symbol windows were exercised).
- **A cell conflict** on real OpenAccess data (both edit an unclaimed cell):
  covered with stand-in files by test-integration; claims make it rare.

## Click-through before a release

`bash forge/tests/demo-world.sh` builds a throwaway member and lead with two
published projects; see [maintaining.md](../maintaining.md#tests).
