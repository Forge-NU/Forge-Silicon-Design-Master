#!/usr/bin/env bash
# forge gui: open the Forge Silicon Design Hub (forge/gui/hub.py). Falls back to the
# older zenity launcher (gui.sh) when the system Python cannot load GTK 3 and
# VTE, or when FORGE_HUB_LEGACY=1.
#
# Usage: forge gui [--selftest --shots DIR]
set -uo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
# The Hub needs the system python3 (python3-gobject, GTK 3.22, VTE 2.91);
# a conda or module python3 on PATH usually lacks them.
py=/usr/bin/python3
[[ -x $py ]] || py=$(command -v python3 || true)
probe='import gi
gi.require_version("Gtk", "3.0"); gi.require_version("Vte", "2.91")
from gi.repository import Gtk, Vte'
if [[ -z ${FORGE_HUB_LEGACY:-} && -n $py ]] && "$py" -c "$probe" 2>/dev/null; then
    exec "$py" "$here/../gui/hub.py" "$@"
fi
echo 'forge: the Design Hub needs python3-gobject with GTK 3 and VTE; opening the simple launcher instead.' >&2
exec bash "$here/gui.sh" "$@"
