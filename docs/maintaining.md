# Maintaining the Forge tools (admins)

For the people who change Forge-Silicon-Design-Master. Everything here
reaches every member's account, so change it carefully.

## Who can change what

- **The master's `main`**: only admins push. In the repository's GitHub
  settings, add a branch rule (or ruleset) for `main` that restricts pushes
  to the admins, blocks force pushes and deletion. Everyone else proposes
  changes by pull request (catalog entries, fixes).
- **Project repositories**: their members push straight to `main`; no pull
  requests. Project leads should still block force pushes and deletion of
  `main` ([starting-a-project.md](starting-a-project.md)).
- Work on a clone of the master: `git clone git@github.com:Forge-NU/Forge-Silicon-Design-Master.git`,
  then `bash install.sh` from it makes that clone the master your own
  `forge` command and app use. Run `bash install.sh` from
  `~/.local/share/forge-silicon/master` to go back.

## How members get changes

Members run **Help & settings > Update Forge tools** (`forge update-tools`),
which fast-forwards their master checkout to the branch it tracks
(`origin/main`), then refreshes their menu entries. So **whatever is on
`main` reaches members at their next update**: keep `main` working at all
times, and finish work on a branch before merging it.

`forge update-tools` only fast-forwards: it refuses (and tells the member to
ask an admin) when the member's master has local commits that are not on
`main`, or local edits to tracked files. The app checks for updates in the background
when it starts (`forge update-tools --check`: exit 0 up to date, 10 update
available, 1 error) and then marks the **Help & settings** tab "(update)"
and highlights **Update Forge tools**. A project's `FORGE_MASTER_MIN` only warns members with older tools;
it never blocks them.

Changes to `forge/skel/` only affect projects created afterwards (and areas
added later with `forge enable`); existing files are never rewritten. Tell project leads if they should copy
something by hand.

## Releases

1. Make sure `bash forge/tests/run.sh` passes and, for changes to tool
   start-up, `forge doctor --run` passes in a real project.
2. Set `forge/VERSION` to the release (`0.1.0-dev` becomes `0.1.0`). Use semantic
   versions: the last number for fixes, the middle for new commands or
   options, the first for changes that break projects.
3. Commit, then tag and push both:

   ```bash
   git tag -a v0.1.0 -m "Forge tools 0.1.0"
   git push origin main v0.1.0
   ```

4. Set `forge/VERSION` to the next `-dev` version (`0.2.0-dev`) in the next
   commit.

Projects reference releases through `FORGE_MASTER_MIN` in their
`forge.conf`, and record the version at tapeout, so every released version
must have its tag.

## Catalog pull requests

`catalog/projects.tsv` lists the projects members can join. When a project
lead proposes a line ([starting-a-project.md](starting-a-project.md#5-add-it-to-the-project-list)),
check:

- exactly five columns, separated by single Tab characters;
- `name` equals `FORGE_PROJECT` in the project's `forge.conf`, and is not
  already used;
- the URL is a Forge-NU repository that exists and has been pushed;
- `areas` is a comma list of `analog`, `digital`, `integration`;
  `status` is `active` or `archived`.

`forge catalog` on your clone shows how it parses. Archive finished projects
(`status` `archived`) rather than deleting their line.

## The interface contract

`docs/dev/interfaces.md` is the contract between the command line, the app
and the Virtuoso menu: command names, options, exit codes and JSON fields.
The app and the menu only call `forge` commands listed there. **Change it in
the same commit as any command it describes**, and keep old JSON keys when
you can (extra keys are allowed), since members may run a new app against
slightly older commands until they update.

## Tests

```bash
bash forge/tests/run.sh
```

Checks the syntax of every shell and Python file (`bash -n`, Python 3.6
parse), then runs each `forge/tests/test-*.sh` in its own sandbox under
`~/.cache` and prints a PASS/FAIL summary (exit 1 if any failed). Run one
with `bash forge/tests/run.sh test-sync.sh`; `FORGE_TEST_KEEP=1` keeps the
sandboxes.

| Test | Covers |
|---|---|
| `test-projects.sh` | new-project, setup, registry, `forge list`/`catalog`/`join`, install and the shim, menu entries, update-tools, `FORGE_MASTER_MIN` |
| `test-sync.sh` | `forge sync` and `forge cell` (claims), the Git hooks, two members against a local bare repository |
| `test-integration.sh` | end to end through the real `forge`: install, new project, two members join from the catalog, claims, share/pull, conflicts and `forge sync resolve`. `FORGE_TEST_HUB=1` adds the Hub selftest; `FORGE_TEST_NETWORK=1` downloads git-lfs |
| `test-tools.sh` | `forge tools`, `launch --detach`, `running`, `stop`, `tasks`, `choices` (fake Cadence) |
| `test-launcher.sh` | `forge eda` / `forge-eda` with a mock Cadence tree |
| `test-stale-locks.sh` | `forge clear-locks` |
| `test-hub.sh` | the Hub (`forge gui --selftest`) on a private Xvfb, task manifests, desktop entries; SKIP without Xvfb |
| `test-virtuoso-menu.sh` | the Forge menu in a real headless Virtuoso on a private Xvfb (about a minute); SKIP without Virtuoso, Motif, Xvfb or the license server |

Only the last two use more than the shell: a private Xvfb (never your
desktop's display) and, for the menu test, Virtuoso and a license. Nothing
needs GitHub. Run the suite before every push to `main`. New commands get a
test; the sandbox helpers are documented at the top of `forge/tests/lib.sh`.
Tests must sandbox every per-user location (see the list in
`docs/dev/interfaces.md`) so they never touch your real registry, shim or
menu.

To click through the app yourself before a release, build a throwaway demo
world: `bash forge/tests/demo-world.sh` makes two published projects, a
member and a second person (the lead) in `~/.cache/forge-demo`, using your
real Cadence tools and PDK but nothing else of your account. Open the
member's Hub with `bash ~/.cache/forge-demo/open-hub.sh`, join Demo Chip,
and play teammate scenarios as the lead (instructions at the top of the
script). Delete the folder afterwards.

## Cadence releases and site settings

`forge/lib/defaults.sh` holds the COE site defaults: the Cadence install
roots, the license server, and one variable per tool release
(`FORGE_VIRTUOSO_RELEASE`, `FORGE_SPECTRE_RELEASE`, `FORGE_DDI_RELEASE`,
`FORGE_XCELIUM_RELEASE`, `FORGE_PEGASUS_RELEASE`, `FORGE_QUANTUS_RELEASE`,
`FORGE_CONFORMAL_RELEASE`, `FORGE_TEMPUS_RELEASE`). When COE installs new
releases, change these, test with `forge doctor --run` in an analog and a
digital project, and release.

- **Virtuoso is capped at IC25.1.** The campus license server offers
  Virtuoso features only up to 25.1, so IC261 fails license checkout
  (`ELI-00138`). Keep `FORGE_VIRTUOSO_RELEASE=IC251` until the server
  offers 26.x features.
- A project that must stay on a release pins it in its `forge.conf`;
  defaults only move projects that do not pin.
- Tempus lives in the older tree (`FORGE_CADENCE_LEGACY_ROOT`), as do the
  generic Cadence PDKs.
- The only Synopsys tool is the legacy 32-bit HSPICE, through
  `forge eda hspice`: each user runs `bash forge/libexec/bootstrap-hspice.sh`
  once and sets `FORGE_SYNOPSYS_LICENSE` in their `config.sh`.

PDK changes: [pdk.md](pdk.md#adding-a-new-pdk-or-version-admins).

## Cell lock back end

Claims ([working-together.md](working-together.md)) have two back ends,
chosen by `FORGE_LOCK_BACKEND` (site default in `forge/lib/defaults.sh`, or
per project in `forge.conf`); **Help & settings** shows which one a project
uses:

- `claims` (default, in use): one committed file per claimed cell,
  `analog/claims/<lib>/<cell>`, pushed to `main`; the first push wins.
- `lfs` (**untested on GitHub**): a Git LFS lock on the same path
  `analog/claims/<lib>/<cell>`. The file need not exist and nothing is
  stored in LFS. `forge install` installs git-lfs 3.8.1 per user when
  `FORGE_LOCK_BACKEND=lfs` (`forge/libexec/bootstrap-git-lfs.sh`, checked by
  SHA-256, into `~/.local/share/forge-silicon`, on the `PATH` of forge
  commands only; it does not run `git lfs install`). git-lfs is not
  installed on VLAB.

In both, the Forge `pre-push` hook refuses pushes that change a cell
someone else holds; GitHub itself enforces nothing.

Do not switch until `lfs` has been tested on GitHub. Test plan (needs a
scratch repository in Forge-NU and two GitHub accounts, A and B, on VLAB):

1. A: `forge new-project lfstest --analog --remote <scratch URL>`, add
   `FORGE_LOCK_BACKEND=lfs` to `forge.conf`, commit, push, and add a shared
   library with one cell. A and B: `forge join <URL>`, then `forge install`
   from inside the checkout (so it reads `forge.conf` and installs git-lfs).
2. A: `forge cell edit LIB/CELL`. Does GitHub accept a lock on a path that
   is not stored in LFS and does not exist? B: `forge cell list` should show
   A holding it, and `forge cell edit LIB/CELL` should be refused.
3. B: change the cell's files anyway and `forge sync share -m test`: the
   `pre-push` hook should refuse. Then `git -c core.hooksPath=/dev/null push`:
   GitHub is expected to accept it (no server-side enforcement).
4. A: `forge cell done LIB/CELL --discard`; B: `forge cell edit LIB/CELL`
   now succeeds. Then A frees B's cell with
   `forge cell release LIB/CELL --force --reason test`.

Record the results in `docs/dev/status.md`. If step 2 fails, LFS locks cannot work
without storing cells in LFS, and claims stay the back end.

## Housekeeping

- Never modify `vendor/pdk/` archives or their license files
  ([pdk.md](pdk.md#licenses)).
- No example designs in this repository; projects hold their own.
- `docs/dev/status.md` records what is verified and what is not; keep it current.
- Commit messages describe the change; no generated-by lines.
