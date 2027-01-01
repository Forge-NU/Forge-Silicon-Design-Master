#!/usr/bin/env bash
# forge install: make this account ready for Forge Silicon, once per person.
# install.sh at the top of the master runs it; rerun it any time.
#
# Usage: forge install [--no-bootstrap] [--no-desktop]
#
#   - remembers this master checkout (~/.config/forge-silicon/master), so the
#     "forge" command and the menu entries use these tools
#   - private Motif (Virtuoso, Innovus, Tempus) and Xvfb (ADE) libraries under
#     ~/.local/share/forge-silicon (skipped when present; --no-bootstrap skips)
#   - git-lfs, when FORGE_LOCK_BACKEND=lfs
#   - the "forge" command in ~/.local/bin
#   - the Forge Silicon menu entry (--no-desktop skips)
# Projects are added afterwards: forge join NAME, or from the Forge Silicon Design Hub.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
bootstrap=1 desktop=1
for a in "$@"; do
    case $a in
      --no-bootstrap) bootstrap=0;;
      --no-desktop) desktop=0;;
      -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
      *) forge_die "unknown option: $a";;
    esac
done
step() { printf '\n== %s ==\n' "$*"; }
echo "Installing Forge Silicon tools $FORGE_VERSION for $USER from $FORGE_MASTER"

step 'Forge tools'
forge_record_master
echo "Using $FORGE_MASTER (recorded in $FORGE_CONFIG_DIR/master)"

step 'Private libraries (shared by all your projects)'
if (( bootstrap )); then
    if [[ -r $FORGE_MOTIF_ROOT/usr/lib64/libXm.so.4 ]]; then echo "Motif: ok ($FORGE_MOTIF_ROOT)"
    else bash "$FORGE_HOME/libexec/bootstrap-motif.sh"; fi
    if [[ -x /usr/bin/Xvfb ]]; then echo 'Xvfb: provided by this host'
    elif [[ -x $FORGE_XVFB_ROOT/usr/bin/Xvfb ]]; then echo "Xvfb: ok ($FORGE_XVFB_ROOT)"
    else bash "$FORGE_HOME/libexec/bootstrap-xvfb.sh"; fi
    if [[ ${FORGE_LOCK_BACKEND:-claims} == lfs ]]; then
        if command -v git-lfs >/dev/null; then echo "git-lfs: ok ($(command -v git-lfs))"
        elif [[ -f $FORGE_HOME/libexec/bootstrap-git-lfs.sh ]]; then bash "$FORGE_HOME/libexec/bootstrap-git-lfs.sh"
        else forge_warn 'FORGE_LOCK_BACKEND=lfs but git-lfs is not installed and this version cannot install it.'; fi
    fi
else
    echo 'Skipped (--no-bootstrap).'
fi

step 'The forge command'
forge_install_shim

if (( desktop )); then
    step 'Menu entries'
    bash "$FORGE_HOME/libexec/install-desktop.sh" --quiet || forge_warn 'menu entries not installed; run: forge desktop'
fi

cat <<EOF

Done. Next, join a project:
  in the Forge Silicon Design Hub (Activities, search "Forge"), or
  forge catalog              the projects you can join
  forge join NAME            clone one into ~/projects/NAME and set it up
EOF
