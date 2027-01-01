#!/usr/bin/env bash
# forge update-tools: bring these Forge tools (your master checkout) up to
# date with GitHub. Projects are not touched; they pick up the new tools at
# their next forge command.
#
# Usage: forge update-tools [--check]
#   --check   only look: exit 0 when up to date, 10 when an update is
#             available (prints the new version), 1 on an error
# Updates only fast-forward; local edits to the master (admins) are never
# overwritten.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
check=0
for a in "$@"; do
    case $a in
      --check) check=1;;
      -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
      *) echo "Usage: forge update-tools [--check]" >&2; exit 2;;
    esac
done
m=$FORGE_MASTER
git -C "$m" rev-parse --git-dir >/dev/null 2>&1 ||
    forge_die "$m is not a Git clone, so it cannot update itself. Reinstall with install.sh."
upstream=$(git -C "$m" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null) ||
    forge_die "$m has no upstream branch to update from (detached, or a local branch with no remote)."
remote=${upstream%%/*}
if ! GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=${GIT_SSH_COMMAND:-ssh -o BatchMode=yes} \
     git -C "$m" fetch --quiet --tags "$remote" 2>/dev/null; then
    forge_die "could not reach $(git -C "$m" remote get-url "$remote" 2>/dev/null || echo "$remote") to check for updates (offline?)."
fi
new_version=$(git -C "$m" show '@{u}:forge/VERSION' 2>/dev/null | head -n 1)
new_version=${new_version:-unknown}
if git -C "$m" merge-base --is-ancestor '@{u}' HEAD; then
    echo "Forge tools are up to date ($FORGE_VERSION)."
    exit 0
fi
if ! git -C "$m" merge-base --is-ancestor HEAD '@{u}'; then
    forge_die "$m has local commits that are not on $upstream; an admin must merge them by hand."
fi
if (( check )); then
    echo "$new_version"
    echo "An update is available: $FORGE_VERSION -> $new_version. Get it with: forge update-tools" >&2
    exit 10
fi
[[ -z $(git -C "$m" status --porcelain --untracked-files=no) ]] ||
    forge_die "$m has local edits; an admin must commit or discard them before updating."
git -C "$m" merge --quiet --ff-only '@{u}'
echo "Updated Forge tools: $FORGE_VERSION -> $(cat "$m/forge/VERSION")"
# Refresh the menu entries the new version writes, if you have them.
if [[ -f ${XDG_DATA_HOME:-$HOME/.local/share}/applications/forge-silicon.desktop ]]; then
    bash "$m/forge/bin/forge" desktop --quiet || forge_warn 'menu entries not refreshed; run: forge desktop'
fi
