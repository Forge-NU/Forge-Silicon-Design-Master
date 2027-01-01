# shellcheck shell=bash
# Site defaults shipped with Forge Silicon Design Master: Northeastern COE VLAB, Rocky Linux 8.
# Lowest precedence. Override per project in forge.conf, for all your projects
# in ~/.config/forge-silicon/config.sh, or per checkout in config/local.sh.
# Do not put passwords or license files in any of them.

# Cadence 2025/2026 releases COE installed in October 2026.
FORGE_CADENCE_ROOT=/ECEnet/Apps1/linux/Cadence
# The older tree still holds the PDKs and Tempus (SSV251), which the new tree lacks.
FORGE_CADENCE_LEGACY_ROOT=/ECEnet/Apps1/linux/cad2024/tools
FORGE_PDK_ROOT=$FORGE_CADENCE_LEGACY_ROOT/PDKs
FORGE_CADENCE_LICENSE=5280@cadencelm.coe.neu.edu

# Tool releases (folder names under FORGE_CADENCE_ROOT). The campus license
# serves Virtuoso features only up to 25.1, so IC261 fails checkout
# (ELI-00138); switch once the server offers 26.x features.
FORGE_VIRTUOSO_RELEASE=IC251
FORGE_SPECTRE_RELEASE=SPECTRE251
FORGE_DDI_RELEASE=DDI261           # Genus, Innovus
FORGE_XCELIUM_RELEASE=XCELIUM2603
FORGE_PEGASUS_RELEASE=PEGASUS251
FORGE_QUANTUS_RELEASE=QUANTUS261
FORGE_CONFORMAL_RELEASE=CONFRML261
FORGE_TEMPUS_RELEASE=SSV251        # under FORGE_CADENCE_LEGACY_ROOT

# PDK recipe (forge/libexec/pdk.py). "none" sets up workspaces without a PDK.
FORGE_PDK=sky130_0.1.0_scl_9T_0.1.2
# Extra folders searched for PDK archives (colon-separated), before the
# master's vendor/pdk. Archives are needed only the first time; an installed
# PDK is shared by all your projects.
FORGE_PDK_ARCHIVES=
# Optional base URL to download missing archives from (checked by SHA-256).
FORGE_PDK_URL=

# Optional extra setup script sourced before the tool environment; empty by
# default because the EECE7353 cadence24.sh selects IC618 and its OpenAccess.
FORGE_COURSE_SETUP=

# Per-user state shared by every project: Motif, Xvfb and installed PDKs.
FORGE_EDA_STATE=$HOME/.local/share/forge-silicon
FORGE_MOTIF_ROOT=$FORGE_EDA_STATE/motif-2.3.4-24.el8_10.x86_64
FORGE_XVFB_ROOT=$FORGE_EDA_STATE/xvfb-1.20.11-28.el8_10.3
FORGE_HSPICE_ROOT=$FORGE_EDA_STATE/hspice32

# Where "forge join" clones projects: ~/projects/<name>.
FORGE_PROJECTS_ROOT=$HOME/projects

# Per-user, per-checkout workspaces (Virtuoso run folder, scratch libraries,
# tool runs) are made under this folder: ~/forge-work/<project>.
FORGE_WORK_ROOT=$HOME/forge-work

# Tool runs kept per kind in the workspace's build/ (sim-BLOCK, synth-BLOCK,
# cosim-BENCH, ...); older ones are deleted when a new run starts. 0 keeps all.
FORGE_KEEP_RUNS=10

# Virtuoso GUI scale (empty keeps Qt's default size).
FORGE_VIRTUOSO_SCALE=1.5
# Who may edit which analog cell: "claims" (claim files committed to the
# project's main branch) or "lfs" (Git LFS locks; needs git-lfs, untested).
FORGE_LOCK_BACKEND=claims

# Keep edit locks from other hosts when running Virtuoso on two hosts at once.
FORGE_KEEP_REMOTE_LOCKS=0
