# Starting a project (project leads)

A project is its own Git repository in the **Forge-NU** GitHub organization,
holding design data only. The Forge tools make its first version from the
skeleton in the master (`forge/skel/`). Do this once per project. You need
the Forge tools installed and GitHub access set up
([getting-started.md](getting-started.md)); setting up GitHub access also
records the name and email Git puts on the first commit.

## 1. Choose a name and the areas

- **Name**: a short id, 2-32 lower-case letters, digits, `-` and `_`,
  starting with a letter (`adc-2027`). It names the repository, everyone's
  workspace (`~/forge-work/<name>`) and the catalog entry. Pick it for good.
- **Title**: shown in the app (`Low-power ADC`); no quotes, `$`, `\`, `|`
  or `&`.
- **Areas**: analog (Virtuoso libraries), digital (RTL, filelists, Genus
  flow), or both. `integration/` (chip top level, and co-simulation when
  both areas exist) is always included. You can add the other area later.

## 2. Make the empty GitHub repository

On GitHub, in the Forge-NU organization, create a new repository with the
project's name. Leave it **empty**: no README, license or `.gitignore` (the
Forge tools make those). Copy its SSH address,
`git@github.com:Forge-NU/<name>.git`.

Under **Settings > Collaborators and teams**, give your team members
**Write** access. Members commit straight to `main`, so do not require pull
requests. Do turn on a branch rule for `main` that blocks force pushes and
deletion; nothing else is needed.

## 3. Create the project

In the Forge Silicon Design Hub, press **New project...** (bottom of the left
column). Fill in **Name** and **Title**, keep or untick **Analog design**
and **Digital design** (both are ticked; keep at least one), check
**Folder** (default `~/projects/<name>`) and paste the **GitHub address**
from step 2, then press **Create project**. The app creates the project and
then sets it up for you; progress shows in the bottom panel.

In a terminal:

```bash
forge new-project adc-2027 --title "Low-power ADC" --analog --digital \
    --remote git@github.com:Forge-NU/adc-2027.git
forge --repo ~/projects/adc-2027 setup
```

For a single-area project give only `--analog` or only `--digital`; with
neither flag you get both. This makes the folder with `forge.conf`, the
areas, `README.md`, `docs/`, `.gitignore`, `.gitattributes` and
`config/local.example.sh`, makes it a Git repository on `main` with one
commit, and adds the GitHub address as `origin`. It does not upload
anything.

## 4. Fill in the README and publish

Edit `README.md` (what the chip does, who owns which block, the schedule)
and look over `forge.conf`. Then upload the project: select it in the app,
press **Sync > Share my work...**, keep everything ticked, write a note
such as "Describe the project" and press **Share with the team**. The first
share uploads the whole project to the empty GitHub repository. In a
terminal:

```bash
forge --repo ~/projects/adc-2027 sync share -m "Describe the project"
```

If you left out the GitHub address in step 3, Forge says the project is
not connected to GitHub yet. Add it once in a terminal (the app's bottom
panel has **Show terminal**):
`git -C ~/projects/adc-2027 remote add origin git@github.com:Forge-NU/adc-2027.git`,
then share again.

## 5. Add it to the project list

Members join from the catalog, `catalog/projects.tsv` in the master. Propose
your line by pull request to Forge-Silicon-Design-Master; an admin reviews
and merges it, and members see it after their next **Update Forge tools**.

On GitHub, open `catalog/projects.tsv` in Forge-Silicon-Design-Master and
press the pencil (edit) button; GitHub makes your copy and the pull request
for you. Add one line with five columns separated by single **Tab**
characters (not spaces):

```
adc-2027	Low-power ADC	git@github.com:Forge-NU/adc-2027.git	analog,digital,integration	active
```

| Column | Value |
|---|---|
| name | exactly `FORGE_PROJECT` from the project's `forge.conf` |
| title | as shown in the app |
| url | the clone address; members need read access on GitHub |
| areas | comma list of `analog`, `digital`, `integration` |
| status | `active`, or `archived` for a finished project (still listed and marked archived) |

Until it is merged, members can join by address:
`forge join git@github.com:Forge-NU/adc-2027.git`.

## Requiring a tools version

If the project needs a feature from a newer Forge release, set the oldest
version that works in `forge.conf` and share it:

```bash
FORGE_MASTER_MIN=0.2.0
```

Members with older tools then get a warning on every command telling them
to update (nothing fails). `forge version` prints the version you have.

Pin tool releases or the PDK in `forge.conf` too, when the project must not
follow the Forge defaults (`FORGE_VIRTUOSO_RELEASE=IC251`,
`FORGE_PDK=...`); see [multiple-projects.md](multiple-projects.md#settings-and-their-precedence)
and [pdk.md](pdk.md).

## Adding an area later

```bash
forge --project adc-2027 enable digital     # or: enable analog
forge --project adc-2027 setup
```

This copies the area's folders (and `integration/`, if missing) from the
skeleton. Share the new folders with **Share my work**; each member then
runs **Help & settings > Run setup again**.

## At tapeout

Record exactly which tools produced the design, so it can be reproduced:

1. Note the Forge tools version and commit:
   `forge version` and `git -C ~/.local/share/forge-silicon/master rev-parse --short HEAD`.
2. Set `FORGE_MASTER_MIN` in `forge.conf` to that version, and pin the tool
   releases and `FORGE_PDK` that were used (`forge info` lists them). Share.
3. Tag the project, with the tools version in the message, and push the tag:

   ```bash
   git tag -a tapeout-2027-05 -m "Tapeout. Forge tools 0.3.0 (master abc1234), IC251, DDI261, PDK sky130_0.1.0_scl_9T_0.1.2"
   git push origin tapeout-2027-05
   ```

Admins tag every Forge release `vX.Y.Z`, so the version alone finds the
tools again ([maintaining.md](maintaining.md#releases)).
