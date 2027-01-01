# @TITLE@

Forge Silicon design project `@NAME@`.

<!-- Replace with: what the chip does, the team and who owns which block,
     the schedule and the tapeout target. -->

## Areas

@AREAS@

This repository holds design data only. The tools (`forge`, the Forge
Silicon app, setup scripts, the PDK) come from
[Forge Silicon Design Master](https://github.com/Forge-NU/Forge-Silicon-Design-Master),
installed once per person.

## Join the project

On a COE VLAB Rocky Linux 8 desktop:

1. If you have never used Forge before, open a terminal once and paste:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/Forge-NU/Forge-Silicon-Design-Master/main/install.sh | bash
   ```

2. Open **Activities**, search for **Forge Silicon Design Hub**, press **Join a
   project...** and pick `@NAME@`. Or, in a terminal: `forge join @NAME@`.

After that you can work without the terminal: the Forge Silicon Design Hub starts
this project's tools (Launch tab), runs its common tasks (Tasks tab) and
shares your work (Cells and Sync tabs). In a terminal, the same things are:

```bash
forge tools                  # this project's tools, and whether they can start
forge launch virtuoso        # start one in your workspace, ~/forge-work/@NAME@
forge doctor --run           # start each tool once to check tools, licenses and the PDK
forge help                   # everything else
```

Settings shared by the team are in `forge.conf`; your own go in
`config/local.sh` (see `config/local.example.sh`, not committed).

## Guides

- [Getting started](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/getting-started.md)
- [Working together](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/working-together.md): claiming cells, Get latest,
  Share my work, conflicts
- [The Forge Silicon Design Hub](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/hub.md)
- [Where things go](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/layout.md)
