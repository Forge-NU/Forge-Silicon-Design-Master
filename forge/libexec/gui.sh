#!/usr/bin/env bash
# Forge Silicon launcher: pick a project, then start a Cadence tool or do a
# common task, without typing commands. Uses zenity dialogs (installed on the
# VLAB Rocky 8 GNOME desktop). Open it from Activities > "Forge Silicon Design Hub"
# (installed by "forge desktop"), or run: forge gui
#
#   forge gui                     the launcher
#   forge gui --launch TOOL [ARGS]  start TOOL for the current checkout and
#                                 report a failed start in a dialog (used by
#                                 the per-project menu entries)
#   forge gui --actions DIR       print the menu for checkout DIR (for tests)
#   forge gui --do KEY DIR        run one menu entry for checkout DIR (for tests;
#                                 without a display, questions are answered by
#                                 FORGE_GUI_YES=1 and FORGE_GUI_ANSWER=TEXT)
# Every project command goes through "$FORGE_HOME/bin/forge --repo CHECKOUT":
# project checkouts have no forge/ folder of their own.
set -uo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
APP='Forge Silicon Design Hub'
ICON=$FORGE_HOME/share/forge-silicon.svg
have_gui() { [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]] && command -v zenity >/dev/null; }
z() { zenity --title="$APP" --window-icon="$ICON" "$@" 2>/dev/null; }
info() { if have_gui; then z --info --width=460 --no-markup --text="$1"; else echo "$1"; fi; }
error() { if have_gui; then z --error --width=520 --no-markup --text="$1"; else echo "forge: $1" >&2; fi; }
show_text() {  # TITLE FILE
    if have_gui; then z --text-info --width=820 --height=560 --font=monospace --title="$1" --filename="$2"
    else cat -- "$2"; fi
}
ask() {
    if have_gui; then z --question --width=480 --no-markup --text="$1"
    else [[ ${FORGE_GUI_YES:-0} == 1 ]]; fi
}
entry() {  # TEXT: prints what the user typed
    if have_gui; then z --entry --width=560 --text="$1"
    else [[ -n ${FORGE_GUI_ANSWER:-} ]] && printf '%s\n' "$FORGE_GUI_ANSWER"; fi
}

# Tools and tasks offered for a checkout, as KEY<TAB>LABEL<TAB>WHAT IT IS.
actions() {  # CHECKOUT
    local r=$1
    if [[ -d $r/analog ]]; then
        printf 'virtuoso\tVirtuoso\tSchematics, layout and ADE simulation (opens in about a minute)\n'
    fi
    if [[ -d $r/digital ]]; then
        printf 'genus\tGenus\tLogic synthesis, graphical mode\n'
        printf 'innovus\tInnovus\tPlace and route\n'
        printf 'lec\tConformal\tEquivalence checking, graphical mode\n'
    fi
    printf 'simvision\tSimVision\tWaveform viewer for simulation results\n'
    printf 'pull\tGet latest changes\tDownload teammates'"'"' work from GitHub\n'
    printf 'status\tMy changes\tWhat you changed that is not shared yet, and who edits which cell\n'
    printf 'share\tShare my work\tSend your changes to the team (asks for a short note)\n'
    printf 'checkout\tOpen project folder\tThe Git checkout, in the file browser\n'
    printf 'workspace\tOpen workspace folder\tYour private runs, logs and scratch libraries\n'
    printf 'terminal\tOpen a terminal here\tFor the forge and git commands in the docs\n'
    printf 'doctor\tCheck my setup\tTools, licenses, PDK and project files\n'
    printf 'setup\tRun setup again\tAfter the project'"'"'s tools or settings changed\n'
    printf 'shortcuts\tDesktop shortcuts\tPut this project'"'"'s tools on your desktop\n'
    printf 'add\tAdd another project\tJoin one from the Forge project list, or use a folder you cloned\n'
}

open_terminal() {  # DIR [COMMAND]: a terminal that stays open after COMMAND
    local dir=$1 cmd=${2:-} script
    if [[ -n $cmd ]]; then
        script="$cmd; echo; read -r -p 'Finished. Press Enter to close this window. '"
    else
        script='exec bash -i'
    fi
    if command -v gnome-terminal >/dev/null; then
        gnome-terminal --working-directory="$dir" -- bash -c "$script" >/dev/null 2>&1 &
    elif command -v xterm >/dev/null; then
        (cd -- "$dir" && xterm -e bash -c "$script") >/dev/null 2>&1 &
    else
        error 'No terminal program found (gnome-terminal or xterm).'
    fi
}

# Run COMMAND... with a pulsing progress window; leaves output in $out_file.
run_with_progress() {  # TEXT COMMAND...
    local text=$1; shift
    out_file=$(mktemp "${TMPDIR:-/tmp}/forge-gui-XXXXXX")
    "$@" >"$out_file" 2>&1 &
    local pid=$!
    if have_gui; then
        (while kill -0 "$pid" 2>/dev/null; do echo "# $text"; sleep 1; done; echo 100) |
            z --progress --pulsate --auto-close --no-cancel --width=420 --text="$text"
    fi
    wait "$pid"
}

# Start TOOL for checkout REPO in WORKSPACE; tell the user if it fails to start.
start_tool() {  # REPO WORKSPACE LABEL TOOL [ARGS...]
    local repo=$1 ws=$2 label=$3 tool=$4; shift 4
    [[ -d $ws ]] || { error "$label: this project has no workspace yet. Choose \"Run setup again\"."; return 1; }
    mkdir -p -- "$ws/logs"
    local log="$ws/logs/start-$tool-$(date +%Y%m%d-%H%M%S).log" pid alive=1
    (cd -- "$ws" && exec setsid bash "$FORGE_HOME/bin/forge" --repo "$repo" launch "$tool" "$@" </dev/null >"$log" 2>&1) &
    pid=$!
    # Most start-up failures (license, missing setup) happen in the first seconds.
    local wait_s=12
    if have_gui; then
        (for ((i = 1; i <= wait_s; i++)); do
            kill -0 "$pid" 2>/dev/null || break
            echo $((i * 100 / wait_s)); echo "# Starting $label for $(basename -- "$repo")..."
            sleep 1
         done; echo 100) | z --progress --auto-close --no-cancel --width=420 --text="Starting $label..."
    else
        for ((i = 0; i < wait_s; i++)); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
    fi
    kill -0 "$pid" 2>/dev/null || alive=0
    if (( alive )); then
        command -v notify-send >/dev/null &&
            notify-send -i "$ICON" "$APP" "$label is starting. Its window opens shortly. Log: $log" 2>/dev/null
        [[ -n ${DISPLAY:-} ]] || echo "$label started; log: $log"
        return 0
    fi
    wait "$pid"; local rc=$?
    if (( rc != 0 )); then
        error "$label stopped while starting (exit $rc). The log opens next; the last lines usually say why. Choosing \"Check my setup\" can help.

Log file: $log"
        show_text "$label start-up log" "$log"
        return 1
    fi
}

pick_project() {  # prints the chosen checkout, "add", or nothing
    local rows=() name title repo ws
    if [[ -s $FORGE_REGISTRY ]]; then
        while IFS=$'\t' read -r name title repo ws; do
            forge_is_checkout "$repo" || continue
            rows+=("$title" "$name" "$repo")
        done < "$FORGE_REGISTRY"
    fi
    if [[ ${#rows[@]} == 3 ]]; then echo "${rows[2]}"; return; fi
    if [[ ${#rows[@]} == 0 ]]; then echo add; return; fi
    rows+=('Add another project...' '' add)
    z --list --width=760 --height=380 --text='Choose a project' \
      --column=Title --column=Project --column=Folder --print-column=3 "${rows[@]}"
}

add_project() {
    local choice target='' dir rows=()
    # The Forge project list (catalog), as name<TAB>title rows.
    while IFS=$'\t' read -r name title; do rows+=("$name" "$title"); done < <(
        bash "$FORGE_HOME/bin/forge" catalog --json 2>/dev/null | python3 -c '
import json, sys
for p in json.load(sys.stdin):
    if p.get("status") != "archived" and not p.get("joined"):
        print("%s\t%s" % (p["name"], p.get("title") or p["name"]))' 2>/dev/null)
    choice=$(z --list --width=640 --height=380 --text='Add a Forge project' --column=key --column=Project \
             --hide-column=1 --print-column=1 \
             ${rows[@]+"${rows[@]}"} \
             url 'Another project: paste its GitHub address' \
             folder 'I already cloned it: choose its folder') || return 1
    choice=${choice%%|*}
    case $choice in
      '') return 1;;
      url)
        target=$(entry 'Repository address, from the green "Code" button on GitHub
(SSH, git@github.com:..., works once "Set up GitHub access" is done)') || return 1
        [[ -n $target ]] || return 1;;
      folder)
        dir=$(z --file-selection --directory --filename="$HOME/") || return 1
        forge_is_checkout "$dir" || { error "$dir is not a Forge project checkout (no forge.conf naming the project)."; return 1; }
        if run_with_progress 'Setting up the project (the first time can take a few minutes)...' \
               bash "$FORGE_HOME/bin/forge" --repo "$dir" setup; then
            show_text 'Setup finished' "$out_file"
        else
            show_text 'Setup failed: the end of this log says why' "$out_file"
            return 1
        fi
        selected=$dir
        return 0;;
      *) target=$choice;;
    esac
    # forge join clones and sets up; its last stdout line is the checkout.
    if run_with_progress "Joining $target (the first time can take a few minutes)..." \
           bash "$FORGE_HOME/bin/forge" join "$target"; then
        dir=$(tail -n 1 "$out_file")
        show_text 'Joined' "$out_file"
        selected=$dir
    else
        show_text 'Could not join: the end of this log says why' "$out_file"
        return 1
    fi
}

sync_failed() {  # TITLE: explain a failed sync pull/share ($out_file has its output)
    local rc=$?
    { case $rc in
        3) echo 'Forge stopped this to protect your work. Nothing was changed.';;
        1) echo 'It did not finish. If it says you and a teammate changed the same cell or file,'
           echo 'open the Forge Silicon Design Hub (Sync tab) to keep your version or theirs, or run'
           echo 'the "forge sync resolve" line shown below in a terminal.';;
      esac
      echo; cat "$out_file"; } > "$out_file.msg"
    show_text "$1" "$out_file.msg"
}

do_action() {  # REPO WORKSPACE KEY LABEL
    local repo=$1 ws=$2 key=$3 label=$4
    local forge=("$FORGE_HOME/bin/forge" --repo "$1")
    case $key in
      virtuoso) start_tool "$repo" "$ws" Virtuoso virtuoso && return 10;;
      genus)    start_tool "$repo" "$ws" Genus genus -gui && return 10;;
      innovus)  start_tool "$repo" "$ws" Innovus innovus && return 10;;
      lec)      start_tool "$repo" "$ws" Conformal lec -xl -gui && return 10;;
      simvision) start_tool "$repo" "$ws" SimVision simvision && return 10;;
      pull)
        ask "Download teammates' changes into $repo?

Save your work in Virtuoso first and close the cells that changed." || return 0
        if run_with_progress 'Getting latest changes...' bash "${forge[@]}" sync pull; then
            show_text 'Up to date' "$out_file"
        else
            sync_failed 'Could not get changes'
        fi;;
      status)
        out_file=$(mktemp "${TMPDIR:-/tmp}/forge-gui-XXXXXX")
        { echo "Project: $repo"; echo
          bash "${forge[@]}" sync status
          if [[ -d $repo/analog ]]; then echo; echo 'Cells being edited:'; bash "${forge[@]}" cell list; fi
        } > "$out_file" 2>&1
        show_text 'My changes' "$out_file";;
      share)
        local msg
        msg=$(entry 'What did you change? (one line for your teammates, e.g. "Sized the comparator")') || return 0
        [[ -n $msg ]] || { info 'Nothing was shared: a short note is needed.'; return 0; }
        if run_with_progress 'Sharing your work...' bash "${forge[@]}" sync share -m "$msg"; then
            show_text 'Shared' "$out_file"
        else
            sync_failed 'Could not share'
        fi;;
      checkout)  xdg-open "$repo" >/dev/null 2>&1 &;;
      workspace) [[ -d $ws ]] && { xdg-open "$ws" >/dev/null 2>&1 & } || error 'No workspace yet; choose "Run setup again".';;
      terminal)  open_terminal "$repo";;
      doctor)
        run_with_progress 'Checking...' bash "${forge[@]}" doctor
        show_text 'Setup check' "$out_file"
        if ask 'Also start each tool once to prove it works (takes a few minutes)?'; then
            run_with_progress 'Starting each tool once...' bash "${forge[@]}" doctor --run
            show_text 'Tool check' "$out_file"
        fi;;
      setup)
        if run_with_progress 'Running setup...' bash "${forge[@]}" setup; then show_text 'Setup finished' "$out_file"
        else show_text 'Setup failed: the end of this log says why' "$out_file"; fi;;
      shortcuts)
        run_with_progress 'Adding shortcuts...' bash "${forge[@]}" desktop --icons
        show_text 'Desktop shortcuts' "$out_file";;
      add) add_project && return 20;;
    esac
    return 0
}

if [[ ${1:-} == --actions ]]; then actions "${2:?checkout}"; exit 0; fi
if [[ ${1:-} == --do ]]; then
    key=${2:?key} repo=$(realpath -m -- "${3:?checkout}")
    forge_is_checkout "$repo" || forge_die "not a Forge project checkout: $repo"
    ws=$(forge_registry_lookup 3 "$repo" | head -n 1 | cut -f 4)
    label=$(actions "$repo" | awk -F '\t' -v k="$key" '$1 == k { print $2 }')
    [[ -n $label ]] || forge_die "no menu entry $key for $repo"
    do_action "$repo" "$ws" "$key" "$label"
    rc=$?; (( rc == 10 || rc == 20 )) && rc=0
    exit "$rc"
fi
if [[ ${1:-} == --launch ]]; then
    shift
    tool=${1:?tool}; shift
    label=$(actions "$forge_repo" | awk -F '\t' -v k="$tool" '$1 == k { print $2 }')
    forge_need_workspace
    start_tool "$forge_repo" "$FORGE_WORKSPACE" "${label:-$tool}" "$tool" "$@"
    exit
fi
have_gui || forge_die 'the launcher needs a graphical desktop session with zenity; use the forge commands instead (forge help).'

selected=
while :; do
    if [[ -z $selected ]]; then
        selected=$(pick_project) || exit 0
        [[ -n $selected ]] || exit 0
        if [[ $selected == add ]]; then
            selected=
            add_project || { [[ -s $FORGE_REGISTRY ]] || exit 0; continue; }
        fi
    fi
    repo=$selected
    line=$(forge_registry_lookup 3 "$repo" | head -n 1)
    title=$(cut -f 2 <<< "$line"); ws=$(cut -f 4 <<< "$line")
    rows=()
    while IFS=$'\t' read -r key label what; do rows+=("$key" "$label" "$what"); done < <(actions "$repo")
    choice=$(z --list --width=720 --height=560 \
             --text="${title:-$(basename -- "$repo")}   ($repo)" --ok-label=Open --cancel-label=Close \
             --column=key --column=Tool --column='What it is' --hide-column=1 --print-column=1 "${rows[@]}") || exit 0
    [[ -n $choice ]] || continue
    choice=${choice%%|*}
    label=$(actions "$repo" | awk -F '\t' -v k="$choice" '$1 == k { print $2 }')
    do_action "$repo" "$ws" "$choice" "$label"
    case $? in
      10) exit 0;;            # a tool is starting: close the launcher
      20) ;;                  # added a project: $selected is the new one
    esac
done
