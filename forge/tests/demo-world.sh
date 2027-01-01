#!/usr/bin/env bash
# Build a throwaway Forge "demo world" for clicking through the Hub and the
# Virtuoso menu as a member, with a second person (the lead) to play
# teammate scenarios. Not part of run.sh.
#
# Usage: bash forge/tests/demo-world.sh [DIR]      (default ~/.cache/forge-demo)
#
# Everything per-person lives in DIR (registry, projects, workspaces, menu
# entries, Git identity); the real Cadence tools, PDK and Motif from your
# account are used, so tools started from the Hub really start. A fake lead
# publishes two projects to bare repositories in DIR/remotes, listed in
# DIR/catalog.tsv:
#   demo  "Demo Chip"   analog + digital (one digital block; add an analog
#                       library with: cp -r SOMELIB DIR/lead/demo/analog/libs/,
#                       a DEFINE line in its analog/cds.lib, forge sync share)
#   beta  "Beta Logic"  digital only
# Then:
#   bash DIR/open-hub.sh                    the member's Hub on your display
#   source DIR/env.sh                       a member shell (forge on PATH)
#   source DIR/env.sh; source DIR/lead-env.sh; cd DIR/lead/demo
#                                           act as the lead (forge sync/cell ...)
# Delete DIR to throw it all away.
set -euo pipefail
MASTER=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
F=$MASTER/forge/bin/forge
D=$(realpath -m -- "${1:-$HOME/.cache/forge-demo}")
[[ $D == "$HOME/"* ]] || { echo "demo-world: DIR must be inside your home" >&2; exit 2; }
[[ ! -e $D ]] || { echo "demo-world: $D exists; delete it first" >&2; exit 2; }
mkdir -p "$D"/{lead,remotes,leadhome}
uid=$(id -u)
cat > "$D/env.sh" <<EOF
# Source this to work inside the demo world as the member.
for _v in \$(compgen -e); do [[ \$_v == FORGE_* || \$_v == _FORGE_* ]] && unset "\$_v"; done
export FORGE_CONFIG_DIR=$D/config FORGE_WORK_ROOT=$D/forge-work FORGE_SHIM_DIR=$D/bin \\
       FORGE_PROJECTS_ROOT=$D/projects FORGE_DESKTOP_DIR=$D/Desktop XDG_DATA_HOME=$D/share \\
       FORGE_CATALOG=$D/catalog.tsv GIT_CONFIG_GLOBAL=$D/gitconfig GIT_TERMINAL_PROMPT=0
export PATH=$D/bin:\$PATH
EOF
cat > "$D/lead-env.sh" <<EOF
# Source after env.sh to act as the project lead (a second person).
export USER=demolead LOGNAME=demolead GIT_CONFIG_GLOBAL=$D/leadhome/gitconfig \\
       FORGE_CONFIG_DIR=$D/leadhome/config FORGE_WORK_ROOT=$D/leadhome/forge-work \\
       FORGE_SHIM_DIR=$D/leadhome/bin FORGE_PROJECTS_ROOT=$D/leadhome/projects \\
       FORGE_DESKTOP_DIR=$D/leadhome/Desktop XDG_DATA_HOME=$D/leadhome/share
EOF
cat > "$D/open-hub.sh" <<EOF
#!/usr/bin/env bash
# The member's Design Hub on your desktop session.
source $D/env.sh
export DISPLAY=\${DISPLAY:-:0} XAUTHORITY=\${XAUTHORITY:-/run/user/$uid/Xauthority}
cd "\$HOME" && exec forge gui
EOF
chmod +x "$D/open-hub.sh"

source "$D/env.sh"
git config --global user.name 'Demo Member'
git config --global user.email member@demo.invalid
git config --global init.defaultBranch main
bash "$F" install --no-bootstrap --no-desktop >/dev/null
(
    source "$D/lead-env.sh"
    git config --global user.name 'Demo Lead'
    git config --global user.email lead@demo.invalid
    git config --global init.defaultBranch main
    mkdir -p "$FORGE_CONFIG_DIR" && echo "$MASTER" > "$FORGE_CONFIG_DIR/master"
    for p in demo beta; do git init -q --bare "$D/remotes/$p.git"; done
    bash "$F" new-project demo --dir "$D/lead/demo" --title 'Demo Chip' --analog --digital \
        --remote "file://$D/remotes/demo.git" >/dev/null
    bash "$F" new-project beta --dir "$D/lead/beta" --title 'Beta Logic' --digital \
        --remote "file://$D/remotes/beta.git" >/dev/null
    bash "$F" --repo "$D/lead/demo" digital new-block ctrl_fsm >/dev/null
    git -C "$D/lead/demo" add -A
    git -C "$D/lead/demo" commit -qm 'Add the ctrl_fsm block'
    for p in demo beta; do git -C "$D/lead/$p" push -q -u origin main; done
    bash "$F" --repo "$D/lead/demo" setup --no-bootstrap --no-desktop >/dev/null
)
printf '# demo catalog\ndemo\tDemo Chip\tfile://%s\tanalog,digital,integration\tactive\nbeta\tBeta Logic\tfile://%s\tdigital,integration\tactive\n' \
    "$D/remotes/demo.git" "$D/remotes/beta.git" > "$D/catalog.tsv"
echo "Demo world ready: $D"
echo "  bash $D/open-hub.sh     then Join a project > Demo Chip"
