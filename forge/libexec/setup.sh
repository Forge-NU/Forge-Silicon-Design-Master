#!/usr/bin/env bash
# forge setup: make this account ready for the selected project checkout.
# Safe to rerun, and rerun it after pulling changes to forge.conf, enabling an
# area, or moving the checkout. "forge join" runs it for you.
#
# Usage: forge setup [--workspace DIR] [--no-desktop] [--no-bootstrap] [--with-mpw]
#
# Shared by all your projects (done once, skipped when present):
#   - private Motif (Virtuoso, Innovus, Tempus) and Xvfb (ADE) libraries
#   - the project's PDK, installed under ~/.local/share/forge-silicon/pdks
#     from the master's vendor/pdk
#   - the "forge" command in ~/.local/bin (if "forge install" has not made it)
# For this checkout:
#   - a workspace, ~/forge-work/<project> by default: Virtuoso's run folder
#     with a cds.lib that loads the PDK and this checkout's shared libraries
#   - an entry in ~/.config/forge-silicon/projects.tsv linking the two
#   - the Forge Git hooks, and the project's menu entry
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
ws_arg='' desktop=1 bootstrap=1 mpw=()
while [[ $# -gt 0 ]]; do
    case $1 in
      --workspace) ws_arg=${2:?--workspace needs a folder}; shift 2;;
      --no-desktop) desktop=0; shift;;
      --no-bootstrap) bootstrap=0; shift;;
      --with-mpw) mpw=(--with-mpw); shift;;
      -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
      *) forge_die "unknown option: $1";;
    esac
done
forge_need_repo
forge_home_path "$forge_repo"
step() { printf '\n== %s ==\n' "$*"; }
areas=$(forge_areas)
echo "Setting up $FORGE_TITLE ($FORGE_PROJECT) for $USER; areas: ${areas:-none}"

step 'Private libraries (shared by all your projects)'
if (( bootstrap )); then
    if [[ -r $FORGE_MOTIF_ROOT/usr/lib64/libXm.so.4 ]]; then echo "Motif: ok ($FORGE_MOTIF_ROOT)"
    else bash "$FORGE_HOME/libexec/bootstrap-motif.sh"; fi
    if forge_has_area analog; then
        if [[ -x /usr/bin/Xvfb ]]; then echo 'Xvfb: provided by this host'
        elif [[ -x $FORGE_XVFB_ROOT/usr/bin/Xvfb ]]; then echo "Xvfb: ok ($FORGE_XVFB_ROOT)"
        else bash "$FORGE_HOME/libexec/bootstrap-xvfb.sh"; fi
    fi
else
    echo 'Skipped (--no-bootstrap).'
fi

step 'Workspace for this checkout'
existing=$(forge_registry_workspace "$forge_repo")
if [[ -n $ws_arg ]]; then
    ws=$(realpath -m -- "$ws_arg")
elif [[ -n $existing ]]; then
    ws=$existing
else
    # Default ~/forge-work/<project>; a second checkout of the same project
    # (or another project with the same name) gets <project>-2, -3, ...
    ws=$FORGE_WORK_ROOT/$FORGE_PROJECT n=1
    while [[ -n $(forge_registry_lookup 4 "$ws") || ( -f $ws/.forge/repo && $(cat "$ws/.forge/repo") != "$forge_repo" ) ]]; do
        n=$((n + 1)); ws=$FORGE_WORK_ROOT/$FORGE_PROJECT-$n
    done
fi
forge_home_path "$ws"
other=$(forge_registry_lookup 4 "$ws" | cut -f 3 | grep -vxF "$forge_repo" || true)
[[ -z $other ]] || forge_die "workspace $ws already belongs to checkout $other; pick another with --workspace DIR"
if [[ -f $ws/.forge/repo && $(cat "$ws/.forge/repo") != "$forge_repo" && -d $(cat "$ws/.forge/repo") ]]; then
    forge_die "workspace $ws was made for checkout $(cat "$ws/.forge/repo"); pick another with --workspace DIR"
fi
analog=()
forge_has_area analog && analog=(--analog)
python3 "$FORGE_HOME/libexec/pdk.py" setup --pdk "$FORGE_PDK" --state "$FORGE_EDA_STATE" \
    --workspace "$ws" --repo "$forge_repo" --project "$FORGE_PROJECT" "${analog[@]}" "${mpw[@]}" \
    --archives "$FORGE_PDK_ARCHIVES:$FORGE_MASTER/vendor/pdk:$FORGE_EDA_STATE/archives" --url "$FORGE_PDK_URL"
forge_register "$FORGE_PROJECT" "$FORGE_TITLE" "$forge_repo" "$ws"
echo "Registered in $FORGE_REGISTRY"

step 'The forge command'
# "forge install" records the master; record this one if none is usable.
recorded=$(head -n 1 -- "$FORGE_CONFIG_DIR/master" 2>/dev/null || true)
if [[ -z $recorded || ! -f $recorded/forge/bin/forge ]]; then
    forge_record_master
    echo "Using the Forge tools in $FORGE_MASTER"
fi
forge_install_shim

if (( desktop )); then
    step 'Menu entries'
    bash "$FORGE_HOME/libexec/install-desktop.sh" --quiet || forge_warn 'menu entries not installed; run: forge desktop'
fi

step 'Git'
if git -C "$forge_repo" rev-parse --git-dir >/dev/null 2>&1; then
    forge_install_git_hooks
    name=$(git -C "$forge_repo" config user.name || true)
    url=$(git -C "$forge_repo" remote get-url origin 2>/dev/null || true)
    [[ -n $name ]] && echo "Commits as: $name" || echo 'No Git name set; run: forge github-ssh'
    case $url in
      https://github.com/*) echo "origin uses HTTPS; to push without passwords run: forge github-ssh";;
      '') echo 'No origin remote yet: publish the project on GitHub (docs/starting-a-project.md).';;
      *) echo "origin: $url";;
    esac
fi

cat <<EOF

Done. Workspace: $ws
Start Virtuoso:   forge launch virtuoso      (or the Forge Silicon Design Hub in Activities)
Check the tools:  forge doctor --run
EOF
