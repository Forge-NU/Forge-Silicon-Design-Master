#!/usr/bin/env bash
# Sandbox test of forge tools/launch --detach/running/stop and tasks/choices.
# Uses fake Cadence executables; never starts real tools and never touches
# your registry, workspaces, shim or menus.
# TODO: switch to forge/tests/lib.sh (shared sandbox helpers) when it exists.
set -uo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
src_forge=$(dirname -- "$here")        # this checkout's forge/

mkdir -p "$HOME/.cache"
sb=$(mktemp -d "$HOME/.cache/forge-tests-tools-XXXXXX") || exit 1
sb=$(cd -- "$sb" && pwd -P)
launched=()
cleanup() {
    local f pid
    for pid in ${launched[@]+"${launched[@]}"}; do kill -KILL -- "-$pid" "$pid" 2>/dev/null; done
    for f in "$sb"/ws/.forge/run/*.json; do
        [[ -f $f ]] || continue
        pid=$(basename -- "$f" .json)
        [[ $pid =~ ^[0-9]+$ ]] && kill -KILL -- "-$pid" 2>/dev/null
    done
    rm -rf -- "$sb"
}
trap cleanup EXIT

export FORGE_CONFIG_DIR=$sb/config FORGE_WORK_ROOT=$sb/work FORGE_SHIM_DIR=$sb/bin \
       FORGE_PROJECTS_ROOT=$sb/projects FORGE_DESKTOP_DIR=$sb/applications XDG_DATA_HOME=$sb/data
unset DISPLAY WAYLAND_DISPLAY FORGE_ACTIVE_REPO
mkdir -p "$FORGE_CONFIG_DIR" "$FORGE_WORK_ROOT" "$FORGE_SHIM_DIR"

fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }
check() {  # NAME COMMAND...: pass when COMMAND succeeds
    local name=$1; shift
    if "$@"; then pass "$name"; else fail "$name"; fi
}
pycheck() {  # NAME JSON-TEXT PYTHON-EXPRESSION (d is the parsed JSON)
    local name=$1 json=$2 expr=$3
    if python3 -c 'import json, sys
d = json.loads(sys.argv[1])
sys.exit(0 if eval(sys.argv[2]) else 1)' "$json" "$expr" 2>/dev/null; then
        pass "$name"
    else
        fail "$name"; echo "  got: $json" | head -c 2000; echo
    fi
}

# A project checkout with all three areas.
make_project() {  # DIR AREAS...
    local proj=$1; shift
    mkdir -p "$proj"
    echo 'FORGE_PROJECT=demo' > "$proj/forge.conf"
    local a
    for a in "$@"; do
        case $a in
          analog)
            mkdir -p "$proj/analog/libs/mylib/inv/schematic"
            printf -- '-- shared\nDEFINE mylib libs/mylib\n' > "$proj/analog/cds.lib"
            touch "$proj/analog/libs/mylib/cdsinfo.tag";;
          digital)
            mkdir -p "$proj/digital/blocks/counter" "$proj/digital/blocks/notablock"
            touch "$proj/digital/blocks/counter/counter.f";;
          integration)
            mkdir -p "$proj/integration/cosim/b1" "$proj/integration/cosim/empty"
            touch "$proj/integration/cosim/b1/bench.f";;
        esac
    done
}
proj=$sb/proj
make_project "$proj" analog digital integration
if grep -q -- '--repo' "$src_forge/bin/forge"; then
    forge() { bash "$src_forge/bin/forge" --repo "$proj" "$@"; }
    forge_d() { bash "$src_forge/bin/forge" --repo "$1" "${@:2}"; }
else
    cp -a "$src_forge" "$proj/forge"
    forge() { bash "$proj/forge/bin/forge" "$@"; }
    forge_d() { bash "$1/forge/bin/forge" "${@:2}"; }
fi
ws=$sb/ws
mkdir -p "$ws/scratch" "$ws/logs" "$ws/build" "$ws/.forge"
touch "$ws/scratch/cdsinfo.tag"
mkdir -p "$ws/notalib"
printf 'demo\tDemo\t%s\t%s\n' "$proj" "$ws" > "$FORGE_CONFIG_DIR/projects.tsv"

# Fake Cadence tree: virtuoso, genus (fails), simvision (stays up); no innovus.
cad=$sb/cad
export FORGE_CADENCE_ROOT=$cad FORGE_VIRTUOSO_RELEASE=IC FORGE_DDI_RELEASE=DDI \
       FORGE_XCELIUM_RELEASE=XCE FORGE_CONFORMAL_RELEASE=CONF FORGE_MOTIF_ROOT=$sb/motif \
       FORGE_XVFB_ROOT=$sb/xvfb FORGE_PDK=none
mkdir -p "$cad/IC/tools/dfII/bin" "$cad/DDI/bin" "$cad/XCE/tools/bin" "$sb/motif/usr/lib64"
touch "$sb/motif/usr/lib64/libXm.so.4"
printf '#!/bin/sh\nexec sleep 300\n' > "$cad/IC/tools/dfII/bin/virtuoso"
printf '#!/bin/sh\necho "genus args: $*"\necho "license error: no Genus_Synthesis feature" >&2\nexit 1\n' > "$cad/DDI/bin/genus"
printf '#!/bin/sh\necho "simvision $*"\nexec sleep 300\n' > "$cad/XCE/tools/bin/simvision"
chmod +x "$cad/IC/tools/dfII/bin/virtuoso" "$cad/DDI/bin/genus" "$cad/XCE/tools/bin/simvision"
# Keep a site "lec" on PATH from being found.
PATH=$(printf '%s\n' "$PATH" | tr ':' '\n' | while read -r d; do [[ -x $d/lec ]] || printf '%s:' "$d"; done)
export PATH=${PATH%:}

echo "Sandbox: $sb"

# --- tools
out=$(forge tools --json); rc=$?
check 'tools --json exits 0' test "$rc" = 0
pycheck 'tools JSON shape' "$out" \
  'all(set(t) >= {"id","title","area","description","available","reason","args"} for t in d) and [t["id"] for t in d] == ["virtuoso","genus","innovus","lec","simvision"]'
pycheck 'tools availability' "$out" \
  '{t["id"]: t["available"] for t in d} == {"virtuoso": True, "genus": True, "innovus": False, "lec": False, "simvision": True}'
pycheck 'tools reasons' "$out" \
  'all((t["reason"] is None) == t["available"] for t in d) and "innovus" in {t["id"]: t["reason"] for t in d}["innovus"].lower()'
pycheck 'tools default args' "$out" \
  '{t["id"]: t["args"] for t in d} == {"virtuoso": [], "genus": ["-gui"], "innovus": [], "lec": ["-xl","-gui"], "simvision": []}'
out=$(FORGE_MOTIF_ROOT=$sb/nomotif forge tools --json)
pycheck 'tools: virtuoso needs Motif' "$out" \
  '[t for t in d if t["id"] == "virtuoso"][0]["available"] is False and "Motif" in [t for t in d if t["id"] == "virtuoso"][0]["reason"]'
check 'tools table' grep -q 'not available' <<< "$(forge tools)"

# --- tasks
out=$(forge tasks --json); rc=$?
check 'tasks --json exits 0' test "$rc" = 0
pycheck 'tasks: all 11 for a full project' "$out" \
  'sorted(t["id"] for t in d) == sorted(["analog-share-lib","analog-check","analog-export-netlist","digital-new-block","digital-sim","digital-synth","digital-check","cosim","doctor","clear-locks","github-ssh"])'
pycheck 'tasks JSON shape' "$out" \
  'all(set(t) >= {"id","title","area","description","command","inputs","needs_workspace"} and t["command"][0] == "forge" for t in d) and all(set(i) >= {"name","label","type","choices_from","required","default"} for t in d for i in t["inputs"])'
pycheck 'tasks: bool inputs have a flag' "$out" \
  'all(i.get("flag") for t in d for i in t["inputs"] if i["type"] == "bool")'
pycheck 'tasks: placeholders name inputs' "$out" \
  'all(c[1:-1].split(".")[0] in [i["name"] for i in t["inputs"]] for t in d for c in t["command"] if c.startswith("{"))'
dproj=$sb/dproj
make_project "$dproj" digital
if [[ ! -f $dproj/forge/bin/forge ]] && ! grep -q -- '--repo' "$src_forge/bin/forge"; then
    cp -a "$src_forge" "$dproj/forge"
fi
out=$(forge_d "$dproj" tasks --json)
pycheck 'tasks: digital-only project' "$out" \
  'sorted(t["id"] for t in d) == sorted(["digital-new-block","digital-sim","digital-synth","digital-check","doctor","github-ssh"])'
check 'tasks list' grep -q digital-sim <<< "$(forge tasks)"
# A malformed manifest is skipped with a warning.
if [[ -d $proj/forge/tasks ]]; then
    tasks_dir=$proj/forge/tasks
    echo '{"id": "broken",' > "$tasks_dir/zz-broken.json"
    err=$(forge tasks --json 2>&1 >/dev/null); out=$(forge tasks --json 2>/dev/null)
    check 'tasks: malformed manifest warned' grep -q 'zz-broken.json' <<< "$err"
    pycheck 'tasks: malformed manifest skipped' "$out" 'len(d) == 11'
    rm -f -- "$tasks_dir/zz-broken.json"
fi

# --- choices
pycheck 'choices blocks' "$(forge choices blocks --json)" 'd == ["counter"]'
pycheck 'choices benches' "$(forge choices benches --json)" 'd == ["b1"]'
pycheck 'choices analog-libs' "$(forge choices analog-libs --json)" 'd == ["mylib"]'
pycheck 'choices analog-cells' "$(forge choices analog-cells --json)" 'd == ["mylib/inv"]'
pycheck 'choices workspace-libs' "$(forge choices workspace-libs --json)" "d == [\"$ws/scratch\"]"
pycheck 'choices: missing folders give []' "$(forge_d "$dproj" choices analog-cells --json)" 'd == []'
check 'choices plain' test "$(forge choices blocks)" = counter
forge choices nonsense --json >/dev/null 2>&1; rc=$?
check 'choices: unknown kind exits 2' test "$rc" = 2

# --- launch / running / stop
out=$(FORGE_LAUNCH_WAIT=2 forge launch --detach simvision 2>"$sb/err"); rc=$?
pid=$(tail -n 1 <<< "$out")
[[ $pid =~ ^[0-9]+$ ]] && launched+=("$pid")
check 'launch --detach simvision exits 0' test "$rc" = 0
check 'launch prints the pid last' bash -c "[[ '$pid' =~ ^[0-9]+\$ ]] && kill -0 '$pid'"
check 'launch: record written' test -f "$ws/.forge/run/$pid.json"
check 'launch: tool leads its process group' bash -c "[[ \$(ps -o pgid= -p '$pid' | tr -d ' ') == '$pid' ]]"
check 'launch: log in workspace logs/' bash -c "ls '$ws'/logs/simvision-*.log >/dev/null"
rec=$(cat "$ws/.forge/run/$pid.json" 2>/dev/null)
pycheck 'launch: record shape' "${rec:-null}" \
  "set(d) >= {'pid','tool','args','log','started','checkout','proc_start'} and d['pid'] == $pid and d['tool'] == 'simvision' and d['checkout'] == '$proj'"
out=$(forge running --json)
pycheck 'running lists it' "$out" "[r['pid'] for r in d] == [$pid] and set(d[0]) >= {'pid','tool','log','started','args'}"
check 'running table' grep -q simvision <<< "$(forge running)"
# A record whose process is gone is removed.
echo '{"pid": 999999999, "tool": "x", "proc_start": 1}' > "$ws/.forge/run/999999999.json"
pycheck 'running drops stale records' "$(forge running --json)" "[r['pid'] for r in d] == [$pid]"
check 'stale record deleted' test ! -e "$ws/.forge/run/999999999.json"
out=$(FORGE_STOP_WAIT=3 forge stop "$pid"); rc=$?
check 'stop exits 0' test "$rc" = 0
sleep 0.5
check 'stop: process gone' bash -c "! ps -o stat= -p '$pid' | grep -qv Z"
check 'stop: record removed' test ! -e "$ws/.forge/run/$pid.json"
pycheck 'running empty after stop' "$(forge running --json)" 'd == []'

out=$(FORGE_LAUNCH_WAIT=3 forge launch --detach genus 2>"$sb/err"); rc=$?
check 'launch genus (license error) exits 1' test "$rc" = 1
check 'launch failure shows the log' grep -q 'license error' "$sb/err"
check 'launch failure says it stopped' grep -q 'stopped while starting' "$sb/err"
check 'launch failure leaves no record' bash -c "! ls '$ws'/.forge/run/*.json >/dev/null 2>&1"
check 'genus got its default -gui' grep -q 'genus args: -gui' "$sb/err"

# Virtuoso writes its own log: it gets -log <the recorded log> (the file
# "View log" opens); launcher messages go to .start.log, removed when empty.
out=$(FORGE_LAUNCH_WAIT=2 forge launch --detach virtuoso 2>"$sb/err"); rc=$?
vpid=$(tail -n 1 <<< "$out")
[[ $vpid =~ ^[0-9]+$ ]] && launched+=("$vpid")
check 'launch virtuoso exits 0' test "$rc" = 0
rec=$(cat "$ws/.forge/run/$vpid.json" 2>/dev/null)
pycheck 'virtuoso: given the recorded log with -log' "${rec:-null}" \
  "d['args'][:2] == ['-log', d['log']] and d['log'].endswith('.log') and not d['log'].endswith('.start.log')"
check 'virtuoso: no empty .start.log left' bash -c "[[ -z \$(find '$ws/logs' -name 'virtuoso-*.start.log' -empty) ]]"
FORGE_STOP_WAIT=3 forge stop "$vpid" >/dev/null 2>&1

forge stop 12345 >/dev/null 2>"$sb/err"; rc=$?
check 'stop unknown pid exits 3' test "$rc" = 3
check 'stop unknown pid explains' grep -q 'not a tool Forge started' "$sb/err"
forge stop abc >/dev/null 2>&1; rc=$?
check 'stop non-number exits 2' test "$rc" = 2
forge launch --detach nosuchtool >/dev/null 2>&1; rc=$?
check 'launch unknown tool exits 2' test "$rc" = 2

# No workspace: tools unavailable, running empty, launch fails.
: > "$FORGE_CONFIG_DIR/projects.tsv"
pycheck 'tools without workspace' "$(forge tools --json)" \
  'all(not t["available"] and "setup" in t["reason"] for t in d)'
pycheck 'running without workspace' "$(forge running --json)" 'd == []'
forge launch --detach simvision >/dev/null 2>&1; rc=$?
check 'launch without workspace exits 1' test "$rc" = 1

echo
if (( fails )); then echo "test-tools: $fails failed"; exit 1; fi
echo 'test-tools: all passed'
