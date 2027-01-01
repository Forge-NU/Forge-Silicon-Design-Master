#!/usr/bin/env bash
# Install the Forge Silicon tools for your account, once. On a COE VLAB
# Rocky Linux 8 desktop, open a terminal and paste:
#
#   curl -fsSL https://raw.githubusercontent.com/Forge-NU/Forge-Silicon-Design-Master/main/install.sh | bash
#
# That clones Forge-Silicon-Design-Master into
# ~/.local/share/forge-silicon/master (or updates it, if already there) and
# runs "forge install" from it: the "forge" command, the Forge Silicon Design Hub in
# Activities, and the private libraries the Cadence tools need.
#
# Admins working on a clone of the master: "bash install.sh" from that clone
# makes it the master your "forge" command uses.
#
# Options are passed to forge install (--no-bootstrap, --no-desktop).
# Environment: FORGE_MASTER_URL (repository to clone), FORGE_MASTER_DIR
# (where to clone it).

# Everything is inside main, so a download cut short runs nothing.
main() {
    set -euo pipefail
    local url=${FORGE_MASTER_URL:-https://github.com/Forge-NU/Forge-Silicon-Design-Master.git}
    local dest=${FORGE_MASTER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/forge-silicon/master}
    local src=${BASH_SOURCE[0]:-} here=''
    if [[ -n $src && -f $src ]]; then
        here=$(cd -- "$(dirname -- "$src")" && pwd -P)
        [[ -f $here/forge/bin/forge && -f $here/forge/lib/common.sh ]] || here=''
    fi
    command -v git >/dev/null || { echo 'install.sh: git is not installed on this computer.' >&2; exit 1; }
    if [[ -n $here ]]; then
        echo "Using this clone of the Forge tools: $here"
        dest=$here
    elif [[ -d $dest/.git ]]; then
        echo "Updating the Forge tools in $dest ..."
        if ! GIT_TERMINAL_PROMPT=0 git -C "$dest" pull --quiet --ff-only; then
            echo "install.sh: could not update $dest; continuing with the version you have." >&2
        fi
    elif [[ -e $dest ]]; then
        echo "install.sh: $dest exists but is not a Git clone. Move it away and run this again." >&2
        exit 1
    else
        echo "Downloading the Forge tools into $dest (about 100 MB, once) ..."
        mkdir -p -- "$(dirname -- "$dest")"
        GIT_TERMINAL_PROMPT=0 git clone --quiet -- "$url" "$dest" || {
            echo "install.sh: could not clone $url" >&2; exit 1; }
    fi
    exec bash "$dest/forge/bin/forge" install "$@"
}
main "$@"
