#!/usr/bin/env bash
# Graphical tools for the selected project, started in the background and
# tracked per workspace, for the Design Hub and the desktop menu entries.
#
# Usage: forge tools [--json]                     the tools this project uses
#        forge launch --detach [--gui] TOOL [ARGS]  start TOOL in the background
#        forge running [--json]                   tools Forge started for you
#        forge stop PID                           stop one of them
#
# A detached start runs "forge-eda TOOL ARGS" in the workspace in its own
# session, logs to <workspace>/logs/TOOL-<time>.log and records
# <workspace>/.forge/run/<pid>.json. If the tool stops with an error within
# FORGE_LAUNCH_WAIT seconds (default 12), the start fails and the end of the
# log is shown. --gui also shows that in a dialog (for desktop menu entries).
set -uo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
APP='Forge Silicon Design Hub'
ICON=$FORGE_HOME/share/forge-silicon.svg
run_dir=${FORGE_WORKSPACE:+$FORGE_WORKSPACE/.forge/run}

# Tools offered for the project's areas: ID TITLE AREA DEFAULT-ARGS DESCRIPTION
# (DEFAULT-ARGS is a space-separated list, "-" for none).
tool_table() {
    if forge_has_area analog; then
        printf 'virtuoso\tVirtuoso\tanalog\t-\tSchematics, layout and ADE simulation (opens in about a minute)\n'
    fi
    if forge_has_area digital; then
        printf 'genus\tGenus\tdigital\t-gui\tLogic synthesis, graphical mode\n'
        printf 'innovus\tInnovus\tdigital\t-\tPlace and route\n'
        printf 'lec\tConformal\tdigital\t-xl -gui\tEquivalence checking, graphical mode\n'
    fi
    printf 'simvision\tSimVision\tany\t-\tWaveform viewer for simulation results\n'
}
tool_field() {  # ID FIELD-NUMBER: from the table above
    tool_table | awk -F '\t' -v k="$1" -v f="$2" '$1 == k { print $f; exit }'
}

# The program forge-eda would run for TOOL (same paths as forge/bin/forge-eda).
tool_binary() {
    local cad=$FORGE_CADENCE_ROOT
    case $1 in
      virtuoso) echo "$cad/$FORGE_VIRTUOSO_RELEASE/tools/dfII/bin/virtuoso";;
      genus|innovus) echo "$cad/$FORGE_DDI_RELEASE/bin/$1";;
      lec) command -v lec 2>/dev/null || echo "$cad/$FORGE_CONFORMAL_RELEASE/bin/lec";;
      simvision) echo "$cad/$FORGE_XCELIUM_RELEASE/tools/bin/simvision";;
    esac
}
# Why TOOL cannot start, in plain words; empty when it can.
tool_problem() {
    local tool=$1 title=$2 bin
    if [[ -z $FORGE_PROJECT || -z $FORGE_WORKSPACE || ! -d $FORGE_WORKSPACE ]]; then
        echo 'This project has no workspace yet. Run setup first.'; return
    fi
    bin=$(tool_binary "$tool")
    if [[ ! -x $bin ]]; then
        echo "$title is not installed where Forge looks for it ($bin). Ask the lab admin, or check the release settings with: forge info"; return
    fi
    case $tool in
      virtuoso|innovus)
        [[ -r $FORGE_MOTIF_ROOT/usr/lib64/libXm.so.4 ]] ||
            echo "$title needs the Motif library, which is not installed for you yet. Run setup first.";;
    esac
}

cmd_tools() {
    local json=0
    case ${1:-} in
      --json) json=1;;
      '') ;;
      *) echo 'Usage: forge tools [--json]' >&2; exit 2;;
    esac
    local id title area args desc problem rows=''
    while IFS=$'\t' read -r id title area args desc; do
        problem=$(tool_problem "$id" "$title")
        rows+="$id"$'\t'"$title"$'\t'"$area"$'\t'"$args"$'\t'"$desc"$'\t'"$problem"$'\n'
    done < <(tool_table)
    printf '%s' "$rows" | python3 -c '
import json, sys
json_out = sys.argv[1] == "1"
tools = []
for line in sys.stdin.read().splitlines():
    tid, title, area, args, desc, problem = line.split("\t")
    tools.append({"id": tid, "title": title, "area": area, "description": desc,
                  "available": not problem, "reason": problem or None,
                  "args": [] if args == "-" else args.split()})
if json_out:
    print(json.dumps(tools, indent=1))
else:
    print("%-10s %-10s %-8s %s" % ("TOOL", "NAME", "AREA", "STATUS"))
    for t in tools:
        print("%-10s %-10s %-8s %s" % (t["id"], t["title"], t["area"],
              "ready: " + t["description"] if t["available"] else "not available: " + t["reason"]))
' "$json"
}

# /proc/PID/stat fields after the command name: f[0] is field 3 (state),
# f[2] field 5 (process group), f[19] field 22 (start time in clock ticks).
proc_fields() {  # PID: sets array f; fails when there is no such process
    local stat
    stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    [[ -n $stat ]] || return 1
    read -ra f <<< "${stat##*) }"
}
proc_alive() {  # PID [START]: running (not a zombie), yours, and the same process
    local f
    proc_fields "$1" || return 1
    [[ ${f[0]} != Z && ${f[0]} != X ]] || return 1
    [[ -O /proc/$1 ]] || return 1
    [[ -z ${2:-} || ${f[19]} == "$2" ]]
}
group_alive() {  # PGID: any live member of the process group
    ps -e -o pgid=,stat= 2>/dev/null | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { found = 1 } END { exit !found }'
}
record_field() {  # FILE KEY
    python3 -c 'import json, sys
try:
    v = json.load(open(sys.argv[1])).get(sys.argv[2], "")
except Exception:
    v = ""
print("" if v is None else v)' "$1" "$2" 2>/dev/null
}
record_live() {  # FILE: the recorded process is still the one Forge started
    local pid start
    pid=$(record_field "$1" pid); start=$(record_field "$1" proc_start)
    [[ $pid =~ ^[0-9]+$ && $(basename -- "$1" .json) == "$pid" ]] || return 1
    proc_alive "$pid" "$start"
}

have_gui() { [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]] && command -v zenity >/dev/null; }

cmd_launch() {
    local detach=0 gui=0
    while [[ $# -gt 0 ]]; do
        case $1 in
          --detach) detach=1; shift;;
          --gui) gui=1; shift;;
          --) shift; break;;
          -*) echo 'Usage: forge launch --detach [--gui] TOOL [ARGS]' >&2; exit 2;;
          *) break;;
        esac
    done
    [[ $# -ge 1 ]] || { echo 'Usage: forge launch --detach [--gui] TOOL [ARGS]' >&2; exit 2; }
    local tool=$1; shift
    local known
    known=$(sed -n "s/^tools='\(.*\)'$/\1/p" "$FORGE_HOME/bin/forge-eda")
    case " $known " in
      *" $tool "*) ;;
      *) echo "forge: unknown tool: $tool (choose one of: $known)" >&2; exit 2;;
    esac
    local title
    title=$(tool_field "$tool" 2); title=${title:-$tool}
    fail() {  # MESSAGE
        echo "forge: $1" >&2
        if (( gui )) && have_gui; then
            zenity --error --title="$APP" --window-icon="$ICON" --width=560 --no-markup --text="$1" 2>/dev/null
        fi
        exit 1
    }
    if [[ -z $FORGE_PROJECT || -z $FORGE_WORKSPACE || ! -d $FORGE_WORKSPACE ]]; then
        (( gui )) && fail "$title: this project has no workspace yet. Open the Design Hub and run setup first."
        forge_need_workspace
    fi
    # With no arguments a background start opens the tool's graphical mode.
    if [[ $# == 0 ]]; then
        local defaults
        defaults=$(tool_field "$tool" 4)
        if [[ -n $defaults && $defaults != - ]]; then read -ra defaults_a <<< "$defaults"; set -- "${defaults_a[@]}"; fi
    fi
    local ws=$FORGE_WORKSPACE stamp log n=1
    mkdir -p -- "$ws/logs" "$run_dir" || fail "cannot write to the workspace $ws."
    stamp=$(date +%Y%m%d-%H%M%S)
    log="$ws/logs/$tool-$stamp.log"
    while [[ -e $log ]]; do n=$((n + 1)); log="$ws/logs/$tool-$stamp-$n.log"; done
    # Virtuoso writes its own log (CDS.log) and truncates the file it is
    # given, so it gets $log, the file "View log" opens, and the launcher's
    # own messages go beside it in .start.log (removed below when empty).
    local out=$log a
    if [[ $tool == virtuoso ]]; then
        local has_log=0
        for a in "$@"; do [[ $a == -log ]] && has_log=1; done
        if (( ! has_log )); then out=${log%.log}.start.log; set -- -log "$log" "$@"; fi
    fi
    # setsid in this (non-leader) subshell makes a new session without
    # forking, and forge-eda execs the tool, so $! is the tool's pid and its
    # process group id.
    (cd -- "$ws" && exec setsid bash "$FORGE_HOME/bin/forge-eda" "$tool" "$@") </dev/null >"$out" 2>&1 &
    local pid=$! f
    proc_fields "$pid" || true
    local start=${f[19]:-}
    local record="$run_dir/$pid.json"
    python3 - "$record" "$pid" "$tool" "$log" "$(date +%s)" "$forge_repo" "$start" "$@" <<'EOF' || fail "cannot write $record."
import json, os, sys
path, pid, tool, log, started, checkout, start = sys.argv[1:8]
rec = {"pid": int(pid), "tool": tool, "args": sys.argv[8:], "log": log,
       "started": int(started), "checkout": checkout,
       "proc_start": int(start) if start else None}
tmp = path + ".tmp"
with open(tmp, "w") as fh:
    json.dump(rec, fh)
os.rename(tmp, path)
EOF
    # Most start-up failures (license, missing setup) happen in the first seconds.
    local wait_s=${FORGE_LAUNCH_WAIT:-12} i
    [[ $wait_s =~ ^[0-9]+$ ]] || wait_s=12
    if (( gui )) && have_gui; then
        (for ((i = 1; i <= wait_s; i++)); do
            proc_alive "$pid" || break
            echo $((i * 100 / wait_s)); echo "# Starting $title for ${FORGE_TITLE:-$FORGE_PROJECT}..."
            sleep 1
         done; echo 100) |
            zenity --progress --auto-close --no-cancel --title="$APP" --window-icon="$ICON" \
                   --width=420 --text="Starting $title..." 2>/dev/null
    fi
    for ((i = 0; i < wait_s; i++)); do proc_alive "$pid" || break; sleep 1; done
    if ! proc_alive "$pid"; then
        wait "$pid"; local rc=$?
        if (( rc != 0 )); then
            rm -f -- "$record"
            local msg
            [[ -s $log ]] || log=$out
            msg="$title stopped while starting (exit $rc). The last lines of its log:
$( [[ $out != "$log" && -s $out ]] && tail -n 8 -- "$out")
$(tail -n 20 -- "$log" 2>/dev/null)

Log file: $log"
            fail "$msg"
        fi
        rm -f -- "$record"   # finished already; nothing left to track
    fi
    [[ $out == "$log" || -s $out ]] || rm -f -- "$out"
    if (( gui )) && command -v notify-send >/dev/null; then
        notify-send -i "$ICON" "$APP" "$title is starting. Its window opens shortly. Log: $log" 2>/dev/null || true
    fi
    echo "$title started (log: $log)"
    echo "$pid"
}

cmd_running() {
    local json=0
    case ${1:-} in
      --json) json=1;;
      '') ;;
      *) echo 'Usage: forge running [--json]' >&2; exit 2;;
    esac
    local live=() rec
    if [[ -n $run_dir && -d $run_dir ]]; then
        for rec in "$run_dir"/*.json; do
            [[ -f $rec ]] || continue
            if record_live "$rec"; then live+=("$rec"); else rm -f -- "$rec"; fi
        done
    fi
    python3 - "$json" ${live[@]+"${live[@]}"} <<'EOF'
import json, sys, time
out = []
for path in sys.argv[2:]:
    try:
        r = json.load(open(path))
    except Exception:
        continue
    out.append({"pid": r.get("pid"), "tool": r.get("tool"), "log": r.get("log"),
                "started": r.get("started"), "args": r.get("args", [])})
out.sort(key=lambda r: r["started"] or 0)
if sys.argv[1] == "1":
    print(json.dumps(out, indent=1))
elif not out:
    print("No tools started by Forge are running in this project.")
else:
    print("%-8s %-10s %-17s %s" % ("PID", "TOOL", "STARTED", "LOG"))
    for r in out:
        when = time.strftime("%Y-%m-%d %H:%M", time.localtime(r["started"] or 0))
        print("%-8s %-10s %-17s %s" % (r["pid"], r["tool"], when, r["log"]))
EOF
}

cmd_stop() {
    [[ $# == 1 && $1 =~ ^[0-9]+$ ]] || { echo 'Usage: forge stop PID' >&2; exit 2; }
    local pid=$1 rec tool f
    rec=${run_dir:+$run_dir/$pid.json}
    if [[ -z $rec || ! -f $rec ]]; then
        echo "forge: process $pid is not a tool Forge started for you in this project. See the list with: forge running" >&2
        exit 3
    fi
    tool=$(record_field "$rec" tool)
    local title
    title=$(tool_field "$tool" 2); [[ -z $title ]] || tool=$title
    if ! record_live "$rec"; then
        rm -f -- "$rec"
        echo "${tool:-The tool} (process $pid) had already stopped."
        exit 0
    fi
    # Stop the whole process group (the tool and the programs it started),
    # unless the tool is somehow not its group's leader.
    proc_fields "$pid"
    local target=$pid alive=group_alive
    if [[ ${f[2]} != "$pid" ]]; then target=; alive=proc_alive; fi
    local i wait_s=${FORGE_STOP_WAIT:-10}
    [[ $wait_s =~ ^[0-9]+$ ]] || wait_s=10
    kill -TERM -- "${target:+-}$pid" 2>/dev/null
    for ((i = 0; i < wait_s * 5; i++)); do "$alive" "$pid" || break; sleep 0.2; done
    if "$alive" "$pid"; then
        kill -KILL -- "${target:+-}$pid" 2>/dev/null
        for ((i = 0; i < 25; i++)); do "$alive" "$pid" || break; sleep 0.2; done
    fi
    if "$alive" "$pid"; then
        echo "forge: could not stop ${tool:-the tool} (process $pid)." >&2
        exit 1
    fi
    rm -f -- "$rec"
    echo "Stopped ${tool:-the tool} (process $pid)."
}

sub=${1:-}
[[ $# -gt 0 ]] && shift
case $sub in
  tools) cmd_tools "$@";;
  launch) cmd_launch "$@";;
  running) cmd_running "$@";;
  stop) cmd_stop "$@";;
  *) echo 'Usage: forge {tools [--json]|launch --detach [--gui] TOOL [ARGS]|running [--json]|stop PID}' >&2; exit 2;;
esac
