#!/usr/bin/env bash
# forge-silicon-shim: installed as ~/.local/bin/forge by "forge install".
# Safe to delete; "forge install" (or install.sh) puts it back.
#
# Runs the Forge tools in your master checkout (Forge-Silicon-Design-Master):
# $FORGE_MASTER if set, else the folder recorded in
# ~/.config/forge-silicon/master. The tools themselves choose the project.
set -euo pipefail
master=${FORGE_MASTER:-}
if [[ -z $master ]]; then
    record=${FORGE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/forge-silicon}/master
    [[ -r $record ]] && master=$(head -n 1 -- "$record")
fi
if [[ -z $master || ! -f $master/forge/bin/forge ]]; then
    printf 'forge: the Forge tools are not installed%s. Install them with:\n  %s\n' \
        "${master:+ (missing: $master)}" \
        'curl -fsSL https://raw.githubusercontent.com/Forge-NU/Forge-Silicon-Design-Master/main/install.sh | bash' >&2
    exit 1
fi
exec bash "$master/forge/bin/forge" "$@"
