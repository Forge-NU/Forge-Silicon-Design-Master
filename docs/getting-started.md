# Getting started

For every Forge Silicon member, on a Northeastern COE VLAB Rocky Linux 8
desktop. You need a GitHub account and a VLAB login. Most of this is done
once; after that you work from the **Forge Silicon Design Hub**.

1. [Install the Forge tools](#1-install-the-forge-tools-once) (once)
2. [Set up GitHub access](#2-set-up-github-access-once) (once)
3. [Join your project](#3-join-your-project-once-per-project) (once per project)
4. [Open Virtuoso or another tool](#4-open-virtuoso-or-another-tool)
5. [Your first day](#5-your-first-day)

## 1. Install the Forge tools (once)

Open a terminal (Activities, then type **Terminal**) and paste this line:

```bash
curl -fsSL https://raw.githubusercontent.com/Forge-NU/Forge-Silicon-Design-Master/main/install.sh | bash
```

It downloads the Forge tools (about 100 MB, once) into
`~/.local/share/forge-silicon/master` and installs:

- the **Forge Silicon Design Hub**, which you find in **Activities** by typing
  "Forge";
- the `forge` command in `~/.local/bin`;
- private copies of two pieces the Cadence tools need but the VLAB hosts
  may lack (the Motif library and the Xvfb virtual display), under
  `~/.local/share/forge-silicon`.

Nothing outside your home folder is changed. Running it again is safe.

If `curl` cannot reach GitHub, clone the repository and run the installer
from the clone instead:

```bash
git clone https://github.com/Forge-NU/Forge-Silicon-Design-Master.git ~/.local/share/forge-silicon/master
bash ~/.local/share/forge-silicon/master/install.sh
```

If a new terminal says `forge: command not found`, log out and back in once
(so `~/.local/bin` is on your PATH), or type the full path
`~/.local/bin/forge`.

**Keep the tools up to date.** When a newer version exists, the app's tab
reads **Help & settings (update)**; open it and press **Update Forge
tools**, then close and reopen the app. In a terminal: `forge update-tools`.
Updates never change your projects.

## 2. Set up GitHub access (once)

To get a teammate's work and share yours, your VLAB account needs an SSH key
that GitHub knows. One key serves all your projects.

1. Ask your project lead to add your GitHub account to the project's
   repository in the **Forge-NU** organization.
2. In the Forge Silicon Design Hub, open **Help & settings** and press
   **Set up GitHub access**. In a terminal: `forge github-ssh`.
3. It asks for your GitHub username, your name and your email (in the app,
   click into the panel at the bottom and type your answers), then makes a
   key. When it asks for a passphrase, press Enter twice for none: the app
   cannot ask you for one, so with a passphrase, Get latest and sharing
   from the app fail unless the key is already unlocked. It then shows the
   public key. On your own computer, open GitHub, go to **Settings > SSH
   and GPG keys > New SSH key**, and paste it. VLAB's copy and paste to
   your own computer can be unreliable; a screenshot that you convert to
   text works too. The key is one line starting with `ssh-ed25519`.
4. Press Enter when GitHub has the key. It checks that GitHub accepts it
   (`r` shows the key again, `q` stops; rerun it later to continue).

Your name and email go into every change you share, so use the email your
GitHub account knows (or its `noreply` address).

## 3. Join your project (once per project)

In the Forge Silicon Design Hub, press **Join a project...** at the bottom of the
left column, pick your project from the list and press **Join** (projects
marked "you have it" are already in your list). The app
downloads the project into `~/projects/<project>`, makes your private
workspace `~/forge-work/<project>`, installs the project's PDK (a few
minutes the first time) and adds the project to the left column.

In a terminal:

```bash
forge catalog          # the projects you can join
forge join myproject   # download into ~/projects/myproject and set it up
```

A project that is not in the list can be joined by its address:
`forge join git@github.com:Forge-NU/myproject.git`.

You can be in several projects at once; see
[multiple-projects.md](multiple-projects.md).

## 4. Open Virtuoso or another tool

In the app, select the project on the left and open the **Launch** tab.
Press **Virtuoso** (analog projects) or **Genus**, **Innovus**,
**Conformal** (digital projects); **SimVision** is always there. Big tools
take a minute to appear. Each analog project also gets a **Virtuoso -
<project title>** entry in Activities.

In a terminal:

```bash
forge launch virtuoso      # in your workspace ~/forge-work/<project>
forge doctor               # what is set up, and what to fix
forge doctor --run         # also starts each tool once, without windows (a few minutes)
```

Tools always start in your workspace, so their logs, simulation results and
scratch files never land in the shared project. If a tool stops right after
starting, the app shows the end of its log; see
[hub.md](hub.md#troubleshooting).

## 5. Your first day

A normal session, all from the app:

1. **Sync > Get latest** to download what your teammates shared.
2. Analog: in the **Cells** tab, choose **Edit a cell...** for each cell you
   will change (or, in Virtuoso, open the cell and choose **Forge > Edit
   this cell**). Everyone else sees that you are editing it, and it stays
   read-only for them. Cells you have not claimed open read-only in
   Virtuoso.
3. Work in Virtuoso, the digital tools, or a text editor. Save often.
4. **Sync > Share my work...**: tick the changes to send and write a short
   note ("Sized the input pair"). Do this at least at the end of every
   session.
5. Analog: when you are finished with a cell, select it in **Cells** and
   press **Done editing** (or **Forge > Done editing** in Virtuoso), and
   write what you changed: Forge shares the cell and frees it for others.

If you and a teammate changed the same cell or file, Forge changes nothing
and asks which version to keep: **Keep mine**, **Keep theirs** or **Decide
later**. See [working-together.md](working-together.md).

New Virtuoso libraries start in your workspace, where only you see them.
When one is ready for the team, run the task **Share a library with the
team** (Tasks tab, or **Forge > Share library** in Virtuoso), then **Share
my work**.

Your VLAB home has a disk quota (`quota -s` shows yours). A Virtuoso save
that hits it can leave a cell half written, so **Check my setup** warns at
85% and fails at 95%. Forge keeps only the newest 10 tool runs of each kind
in `~/forge-work/<project>/build/` (move one elsewhere to keep it); old
checkouts and `~/.cache` are the next places to look.

How claims, sharing and conflicts work: [working-together.md](working-together.md).
Every part of the app: [hub.md](hub.md).
Where files go: [layout.md](layout.md).

## Quick reference

| In the app | In a terminal |
|---|---|
| Join a project... | `forge join NAME` |
| Launch > Virtuoso | `forge launch virtuoso` |
| Sync > Get latest | `forge sync pull` |
| Sync > Share my work... | `forge sync share -m "what I did"` |
| Cells > Edit a cell... | `forge cell edit LIB/CELL` |
| Cells > Done editing | `forge cell done LIB/CELL --share -m "what I did"` |
| Help & settings > Check my setup | `forge doctor` |
| Help & settings > Update Forge tools | `forge update-tools` |
| (anything else) | `forge help` |
