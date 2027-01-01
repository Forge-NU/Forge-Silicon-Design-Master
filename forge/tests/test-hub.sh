#!/usr/bin/env bash
# Headless test of the Forge Silicon Design Hub (forge/gui/hub.py):
#   - starts a private Xvfb (never the user's desktop; on VLAB, DISPLAY=:100
#     is the user's real GNOME session),
#   - runs "forge gui --selftest" against fake-forge.py and a fake project, which
#     opens every tab and the main dialogs and saves screenshots,
#   - checks the task command templates of the real manifests,
#   - checks the desktop entries "forge desktop" writes.
# Everything lives in a sandbox under ~/.cache that is removed at exit.
#
# Usage: bash forge/tests/test-hub.sh [SHOTS_DIR]   (screenshots kept there)
# TODO: use forge/tests/lib.sh (sandbox helpers) once it is on this branch.
set -uo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
FORGE_HOME=$(dirname -- "$here")
mkdir -p "$HOME/.cache"
sb=$(mktemp -d "$HOME/.cache/forge-tests-hub-XXXXXX")
xvfb_pid=
cleanup() {
    [[ -n $xvfb_pid ]] && kill "$xvfb_pid" 2>/dev/null
    rm -rf -- "$sb"
}
trap cleanup EXIT
export FORGE_CONFIG_DIR=$sb/config FORGE_WORK_ROOT=$sb/work FORGE_SHIM_DIR=$sb/bin \
       FORGE_PROJECTS_ROOT=$sb/projects FORGE_DESKTOP_DIR=$sb/Desktop XDG_DATA_HOME=$sb/data
shots=${1:-$sb/shots}
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }

# --- private X server --------------------------------------------------------
xvfb=/usr/bin/Xvfb
xlib=
if [[ ! -x $xvfb ]]; then
    xvfb=$(ls -d "$HOME"/.local/share/forge-silicon/xvfb-*/usr/bin/Xvfb 2>/dev/null | head -n 1)
    xlib=$(dirname -- "$(dirname -- "$xvfb")")/lib64
fi
[[ -x $xvfb ]] || { echo 'SKIP no Xvfb (run forge setup to install the per-user copy)'; exit 0; }
LD_LIBRARY_PATH=$xlib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} \
    "$xvfb" -displayfd 3 -screen 0 1400x1000x24 -nolisten tcp 3>"$sb/display" 2>"$sb/xvfb.log" &
xvfb_pid=$!
for _ in $(seq 50); do [[ -s $sb/display ]] && break; sleep 0.2; done
[[ -s $sb/display ]] || { cat "$sb/xvfb.log"; fail 'Xvfb did not start'; exit 1; }
export DISPLAY=:$(head -n 1 "$sb/display")
unset WAYLAND_DISPLAY
echo "using private display $DISPLAY"

# --- selftest ------------------------------------------------------------------
fake=$here/fake-forge.py
/usr/bin/python3 "$fake" make-fake-project "$sb/fake"
export FORGE_HUB_FAKE_ROOT=$sb/fake FORGE_HUB_FORGE=$fake
mkdir -p "$shots"
if (cd "$sb" && timeout 180 bash "$FORGE_HOME/bin/forge" gui --selftest --shots "$shots") \
        >"$sb/selftest.log" 2>&1; then
    pass 'hub selftest'
else
    cat "$sb/selftest.log"; fail 'hub selftest'
fi
for s in 01-launch 02-files 03-cells 04-tasks 05-sync 06-help-settings 07-task-output \
         08-terminal 09-join 10-new-project 11-share 12-history 13-edit-cell 14-second-project \
         15-conflict; do
    if [[ -s $shots/$s.png ]]; then pass "screenshot $s"; else fail "screenshot $s missing"; fi
done
if grep -q '^\[conflict\] bias/bgr (2 waiting)' "$sb/selftest.log"; then pass 'conflict dialog offered after a failed pull'
else fail 'conflict dialog not offered after a failed pull'; fi
grep -q 'Traceback' "$sb/selftest.log" && { grep -A5 Traceback "$sb/selftest.log"; fail 'python traceback in selftest'; }
unset FORGE_HUB_FAKE_ROOT FORGE_HUB_FORGE

# --- task command templates (the real manifests) -------------------------------
if /usr/bin/python3 - "$FORGE_HOME" <<'EOF'
import glob, json, os, sys
sys.path.insert(0, os.path.join(sys.argv[1], 'gui'))
import hub
tasks = {}
for f in glob.glob(os.path.join(sys.argv[1], 'tasks', '*.json')):
    t = json.load(open(f))
    tasks[t['id']] = t
cases = [
    ('analog-export-netlist', {'cell': 'adc_core/comparator', 'view': 'schematic'},
     ['forge', 'analog', 'export-netlist', 'adc_core', 'comparator', 'schematic']),
    ('analog-export-netlist', {'cell': 'adc_core/comparator', 'view': ''},
     ['forge', 'analog', 'export-netlist', 'adc_core', 'comparator']),
    ('digital-sim', {'block': 'spi', 'gui': True}, ['forge', 'digital', 'sim', 'spi', '-gui']),
    ('digital-sim', {'block': 'spi', 'gui': False}, ['forge', 'digital', 'sim', 'spi']),
    ('digital-check', {'no_compile': True}, ['forge', 'digital', 'check', '--no-compile']),
    ('doctor', {'run': False}, ['forge', 'doctor']),
    ('analog-share-lib', {'library': '/w/lib1'}, ['forge', 'analog', 'share-lib', '/w/lib1']),
]
bad = 0
for tid, vals, want in cases:
    got = hub.build_command(tasks[tid], vals)
    if got != want:
        print('template %s %r: got %r want %r' % (tid, vals, got, want)); bad += 1
try:
    hub.build_command(tasks['digital-sim'], {'block': '', 'gui': False})
    print('a missing required input was not refused'); bad += 1
except ValueError:
    pass
sys.exit(1 if bad else 0)
EOF
then pass 'task command templates'; else fail 'task command templates'; fi

# --- desktop entries ---------------------------------------------------------------
proj=$sb/projects/demo
mkdir -p "$proj/analog" "$FORGE_CONFIG_DIR"
echo 'FORGE_PROJECT=demo' > "$proj/forge.conf"
printf 'demo\tDemo chip\t%s\t%s\n' "$proj" "$sb/work/demo" > "$FORGE_CONFIG_DIR/projects.tsv"
if bash "$FORGE_HOME/bin/forge" desktop --quiet >"$sb/desktop.log" 2>&1; then
    apps=$XDG_DATA_HOME/applications
    hubentry=$apps/forge-silicon.desktop
    if grep -q '^Exec=/bin/bash .*" gui$' "$hubentry" && grep -qx 'StartupWMClass=forge-silicon' "$hubentry"; then
        pass 'Hub menu entry'
    else
        cat "$hubentry"; fail 'Hub menu entry'
    fi
    v=$(ls "$apps"/forge-silicon-demo-*-virtuoso.desktop 2>/dev/null | head -n 1)
    if [[ -n $v ]] && grep -q -- "--repo \"$proj\" launch --gui virtuoso" "$v" && ! grep -q StartupWMClass "$v"; then
        pass 'per-project Virtuoso entry'
    else
        cat "$v" 2>/dev/null; fail 'per-project Virtuoso entry'
    fi
    [[ ! -e $HOME/.local/share/applications/forge-silicon-demo-* ]] || fail 'wrote outside the sandbox'
else
    cat "$sb/desktop.log"; fail 'forge desktop'
fi

# --- fallback when GTK cannot load -------------------------------------------------
legacy=$(FORGE_HUB_LEGACY=1 bash "$FORGE_HOME/libexec/hub.sh" --actions "$proj" 2>"$sb/legacy.err")
if [[ $legacy == virtuoso* ]] && grep -q 'simple launcher' "$sb/legacy.err"; then
    pass 'zenity fallback'
else
    cat "$sb/legacy.err"; fail 'zenity fallback'
fi

echo "$fails failure(s)"
[[ $fails == 0 ]]
