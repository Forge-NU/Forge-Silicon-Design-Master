# shellcheck shell=bash
# Sourced by every forge command: finds the Forge tools (the master checkout),
# selects the project checkout a command is for, loads its settings and names
# your workspace for it. Source it; do not execute it.
#
# Two kinds of folders:
#   the master    Forge-Silicon-Design-Master: these tools ($FORGE_HOME is its
#                 forge/ folder, $FORGE_MASTER its root), the project catalog,
#                 the PDK archives. One per user, shared by every project.
#   a checkout    a project repository: a folder whose forge.conf sets
#                 FORGE_PROJECT. Holds design data only (no forge/ folder).
#
# Project selection, first match wins (see docs/dev/interfaces.md):
#   1. "forge --repo PATH ..." or "forge --project NAME ..." (the dispatcher
#      passes these in _forge_select_args);
#   2. the checkout, or the workspace (.forge/repo), containing $PWD;
#   3. the only checkout in your registry.
# Otherwise forge_repo is empty; commands that need a project call
# forge_need_repo, which explains and lists your projects. forge/bin/forge
# exports its choice as _FORGE_SELECTED so the scripts it runs agree with it,
# and it never trusts a _FORGE_SELECTED it inherited.
#
# Settings, lowest precedence first:
#   forge/lib/defaults.sh               site defaults shipped with the master
#   <checkout>/forge.conf               the project's choices (committed)
#   ~/.config/forge-silicon/config.sh   yours, for every project
#   <checkout>/config/local.sh          yours, for this checkout (ignored by Git)
#   the environment                     e.g. FORGE_VIRTUOSO_RELEASE=IC261 forge launch virtuoso
#
# One person can have several checkouts. What a forge command exports for one
# checkout must never leak into another (say, a terminal opened from project
# A's Virtuoso and then used in project B). So environment overrides are
# ignored when they were inherited from a different checkout, and the
# project's identity (name, workspace, paths) always comes from the checkout.
#
# API for forge scripts (after sourcing):
#   FORGE_HOME, FORGE_MASTER, FORGE_VERSION    the tools in use
#   forge_repo / FORGE_REPO                    selected checkout, or empty
#   FORGE_PROJECT, FORGE_TITLE, FORGE_WORKSPACE, FORGE_PDK_ENV,
#   FORGE_ANALOG, FORGE_DIGITAL, FORGE_INTEGRATION   (empty without a checkout)
#   forge_need_repo        die unless a checkout is selected (alias forge_need_project)
#   forge_need_workspace   die unless it also has a workspace (forge setup)
#   forge_need_area AREA, forge_has_area AREA, forge_areas
#   forge_is_checkout DIR, forge_registry_lookup FIELD VALUE, forge_register ...
#   forge_die, forge_warn, forge_home_path PATH, forge_workdir, forge_run_dir PREFIX
#   forge_install_shim, forge_record_master, forge_install_git_hooks

forge_die() { printf 'forge: %s\n' "$*" >&2; exit 1; }
forge_warn() { printf 'forge: %s\n' "$*" >&2; }

# Names computed here, never taken from the environment or settings files.
_forge_identity=(FORGE_HOME FORGE_MASTER FORGE_VERSION FORGE_REGISTRY
                 FORGE_PROJECT FORGE_TITLE FORGE_REPO FORGE_ANALOG FORGE_DIGITAL
                 FORGE_INTEGRATION FORGE_WORKSPACE FORGE_PDK_ENV FORGE_ACTIVE_REPO)
_forge_inherited_repo=${FORGE_ACTIVE_REPO-}
declare -A _forge_env=()
for _v in $(compgen -e); do [[ $_v == FORGE_* ]] && _forge_env[$_v]=${!_v}; done
for _v in "${_forge_identity[@]}"; do unset "_forge_env[$_v]" "$_v"; done

FORGE_HOME=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
FORGE_MASTER=$(dirname -- "$FORGE_HOME")
FORGE_VERSION=$(cat -- "$FORGE_HOME/VERSION" 2>/dev/null || echo unknown)
FORGE_CONFIG_DIR=${FORGE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/forge-silicon}
FORGE_REGISTRY="$FORGE_CONFIG_DIR/projects.tsv"
export FORGE_HOME FORGE_MASTER

# ---------------------------------------------------------------- selection
# A project checkout: a folder whose forge.conf sets a non-empty FORGE_PROJECT.
# (Read with grep, not sourced: selection walks up through folders we do not own.)
forge_is_checkout() {
    [[ -n $1 && -f $1/forge.conf ]] &&
        grep -qE '^[[:space:]]*(export[[:space:]]+)?FORGE_PROJECT=["'"'"']?[A-Za-z0-9]' "$1/forge.conf"
}
# Registry of your checkouts, one line each:
#   project <TAB> title <TAB> checkout path <TAB> workspace path
forge_registry_lookup() {  # FIELD VALUE: print matching lines
    [[ -f $FORGE_REGISTRY ]] || return 0
    awk -F '\t' -v f="$1" -v v="$2" '$f == v' "$FORGE_REGISTRY"
}
forge_registry_listing() {  # the registered projects, for messages
    if [[ -s $FORGE_REGISTRY ]]; then
        awk -F '\t' '{ printf "  %-16s %s\n", $1, $3 }' "$FORGE_REGISTRY"
    else
        echo '  (none yet: join one with "forge join NAME", or from the Forge Silicon Design Hub)'
    fi
}
_forge_select_reason=
forge_select() {  # [--repo PATH | --project NAME]: sets forge_repo (may be empty)
    forge_repo='' _forge_select_reason=''
    local d matches n=0 r
    case ${1:-} in
      --repo)
        d=$(realpath -m -- "${2:?--repo needs a folder}")
        # A workspace stands for its checkout.
        [[ -f $d/.forge/repo ]] && ! forge_is_checkout "$d" && d=$(head -n 1 -- "$d/.forge/repo")
        forge_is_checkout "$d" || forge_die "not a Forge project checkout (no forge.conf with FORGE_PROJECT): $2"
        forge_repo=$d; return;;
      --project)
        matches=$(forge_registry_lookup 1 "${2:?--project needs a name}" | cut -f 3)
        [[ -n $matches ]] || forge_die "no project named $2 is set up for you. Yours:
$(forge_registry_listing)"
        [[ $(wc -l <<< "$matches") == 1 ]] || forge_die "you have several checkouts of $2; use --repo PATH with one of:
$matches"
        forge_is_checkout "$matches" || forge_die "the checkout of $2 is gone or moved: $matches (clone it again: forge join $2)"
        forge_repo=$matches; return;;
    esac
    d=$(pwd -P 2>/dev/null || true)
    while [[ -n $d && $d != / ]]; do
        if forge_is_checkout "$d"; then forge_repo=$d; return; fi
        if [[ -f $d/.forge/repo ]]; then
            r=$(head -n 1 -- "$d/.forge/repo")
            forge_is_checkout "$r" || forge_die "this workspace ($d) belongs to a checkout that is gone: $r"
            forge_repo=$r; return
        fi
        d=$(dirname -- "$d")
    done
    if [[ -s $FORGE_REGISTRY ]]; then
        while IFS=$'\t' read -r _ _ r _; do
            forge_is_checkout "$r" && { n=$((n + 1)); d=$r; }
        done < "$FORGE_REGISTRY"
    fi
    if (( n == 1 )); then forge_repo=$d
    elif (( n == 0 )); then _forge_select_reason='you have no Forge project set up yet. Join one with "forge join NAME" (forge catalog lists them) or from the Forge Silicon Design Hub.'
    else _forge_select_reason="you have several projects; cd into one, or add --project NAME before the command (forge --project NAME ...). Yours:
$(forge_registry_listing)"
    fi
}
forge_need_repo() {
    [[ -n $forge_repo ]] && return 0
    forge_die "${_forge_select_reason:-no project selected; cd into a project checkout or use --project NAME. Yours:
$(forge_registry_listing)}"
}
forge_need_project() { forge_need_repo; }

_forge_top=0
if [[ -n ${_FORGE_SELECTED+x} ]]; then
    forge_repo=$_FORGE_SELECTED        # chosen by forge/bin/forge for this run
    _forge_select_reason=${_FORGE_SELECT_REASON:-}
else
    _forge_top=1
    forge_select ${_forge_select_args[@]+"${_forge_select_args[@]}"}
fi
export _FORGE_SELECTED=$forge_repo _FORGE_SELECT_REASON=$_forge_select_reason

# ----------------------------------------------------------------- settings
if [[ -n $_forge_inherited_repo && $_forge_inherited_repo != "$forge_repo" ]]; then
    # Inherited from another checkout's session: drop what belongs to that
    # project (its workspace PDK profile too); keep the user's own settings.
    for _v in "${!_forge_env[@]}"; do
        [[ $_v == FORGE_PDK_CONFIG || $_v == FORGE_SKY130_* ]] && unset "_forge_env[$_v]" "$_v"
    done
fi
unset _forge_inherited_repo
source "$FORGE_HOME/lib/defaults.sh"
if [[ -n $forge_repo ]]; then source "$forge_repo/forge.conf"; fi
if [[ -f $FORGE_CONFIG_DIR/config.sh ]]; then source "$FORGE_CONFIG_DIR/config.sh"; fi
if [[ -n $forge_repo && -f $forge_repo/config/local.sh ]]; then source "$forge_repo/config/local.sh"; fi
for _v in "${!_forge_env[@]}"; do printf -v "$_v" '%s' "${_forge_env[$_v]}"; done
unset _v _forge_env
if [[ -z $forge_repo ]]; then FORGE_PROJECT='' FORGE_TITLE=''; fi
FORGE_PROJECT=${FORGE_PROJECT:-}
FORGE_TITLE=${FORGE_TITLE:-$FORGE_PROJECT}
FORGE_SHIM_DIR=${FORGE_SHIM_DIR:-$HOME/.local/bin}
# Per-user programs Forge installed (git-lfs: libexec/bootstrap-git-lfs.sh).
if [[ -d $FORGE_EDA_STATE/bin && :$PATH: != *":$FORGE_EDA_STATE/bin:"* ]]; then
    export PATH=$FORGE_EDA_STATE/bin:$PATH
fi
FORGE_CATALOG=${FORGE_CATALOG:-$FORGE_MASTER/catalog/projects.tsv}
export FORGE_CONFIG_DIR FORGE_REGISTRY FORGE_CATALOG

# A project may require a minimum version of these tools (forge.conf
# FORGE_MASTER_MIN=X.Y.Z). Warn once per command, never fail.
_forge_vbase() { local v=${1%%[-+]*}; echo "${v#v}"; }
if (( _forge_top )) && [[ -n ${FORGE_MASTER_MIN:-} ]]; then
    _min=$(_forge_vbase "$FORGE_MASTER_MIN") _have=$(_forge_vbase "$FORGE_VERSION")
    if [[ $_min != "$_have" && $(printf '%s\n%s\n' "$_min" "$_have" | sort -V | head -n 1) == "$_have" ]]; then
        forge_warn "project $FORGE_PROJECT needs Forge tools $FORGE_MASTER_MIN or newer; you have $FORGE_VERSION. Update with: forge update-tools (or \"Update Forge tools\" in the app)"
    fi
    unset _min _have
fi

# Optional design areas: the project has one when its folder exists.
forge_has_area() { [[ -n $forge_repo && -d $forge_repo/$1 ]]; }
forge_areas() {
    local a out=()
    for a in analog digital integration; do forge_has_area "$a" && out+=("$a"); done
    echo "${out[*]}"
}
forge_need_area() {
    forge_need_repo
    forge_has_area "$1" || forge_die "this project has no $1/ area. Add it with: forge enable $1"
}

forge_registry_workspace() {  # CHECKOUT: print its workspace, if set up
    forge_registry_lookup 3 "$1" | head -n 1 | cut -f 4
}
forge_register() {  # PROJECT TITLE CHECKOUT WORKSPACE
    mkdir -p -- "$FORGE_CONFIG_DIR"
    local tmp
    tmp=$(mktemp "$FORGE_CONFIG_DIR/.projects.XXXXXX")
    if [[ -f $FORGE_REGISTRY ]]; then
        awk -F '\t' -v r="$3" -v w="$4" '$3 != r && $4 != w' "$FORGE_REGISTRY" > "$tmp"
    fi
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$tmp"
    mv -f -- "$tmp" "$FORGE_REGISTRY"
}

forge_home_path() {
    local target home
    target=$(realpath -m -- "$1") || return 1
    home=$(realpath -e -- "$HOME") || return 1
    [[ "$target" == "$home/"* ]] || forge_die "Path must be inside your home: $1"
}
forge_workdir() {
    forge_home_path "$PWD"
    [[ -O . && -w . ]] || forge_die 'Run from a writable directory you own inside your home.'
}

# The per-user pieces "forge install" and "forge setup" share.
forge_record_master() {  # remember which master the shim runs
    mkdir -p -- "$FORGE_CONFIG_DIR"
    printf '%s\n' "$FORGE_MASTER" > "$FORGE_CONFIG_DIR/master"
}
forge_install_shim() {  # ~/.local/bin/forge; prints what it did
    local shim=$FORGE_SHIM_DIR/forge
    mkdir -p -- "$FORGE_SHIM_DIR"
    if [[ -e $shim ]] && ! grep -q 'forge-silicon-shim' "$shim"; then
        forge_warn "$shim exists and is not the Forge shim; leaving it. Use: bash $FORGE_HOME/bin/forge"
        return 0
    fi
    install -m 755 "$FORGE_HOME/share/forge-shim.sh" "$shim"
    echo "Installed $shim"
    case ":$PATH:" in
      *":$FORGE_SHIM_DIR:"*) ;;
      *) echo "Note: $FORGE_SHIM_DIR is not on your PATH in this shell; log out and in, or use the full path.";;
    esac
}
# Git hooks shipped with the master (cell claims, read-only cells). Run by
# forge setup for the selected checkout; does nothing until the hooks exist.
forge_install_git_hooks() {
    local hooks=$FORGE_HOME/share/git-hooks
    [[ -d $hooks && -n $forge_repo ]] || return 0
    git -C "$forge_repo" rev-parse --git-dir >/dev/null 2>&1 || return 0
    git -C "$forge_repo" config core.hooksPath "$hooks"
    echo "Git hooks: $hooks"
}

# Paths every tool sees: $env(FORGE_DIGITAL) in Tcl, ${FORGE_DIGITAL} in xrun
# filelists, $FORGE_ANALOG in Spectre includes.
FORGE_REPO=$forge_repo
FORGE_ACTIVE_REPO=$forge_repo
FORGE_ANALOG=${forge_repo:+$forge_repo/analog}
FORGE_DIGITAL=${forge_repo:+$forge_repo/digital}
FORGE_INTEGRATION=${forge_repo:+$forge_repo/integration}
FORGE_WORKSPACE=${forge_repo:+$(forge_registry_workspace "$forge_repo")}
FORGE_PDK_ENV=${FORGE_WORKSPACE:+$FORGE_WORKSPACE/.forge/env.sh}
export FORGE_REPO FORGE_ACTIVE_REPO FORGE_ANALOG FORGE_DIGITAL FORGE_INTEGRATION \
       FORGE_WORKSPACE FORGE_PDK_ENV FORGE_PROJECT FORGE_TITLE

forge_need_workspace() {
    forge_need_repo
    [[ -n $FORGE_WORKSPACE && -d $FORGE_WORKSPACE ]] ||
        forge_die "no workspace for $FORGE_PROJECT yet. Run: forge --repo $forge_repo setup"
}
# Make a fresh run folder under the workspace's build/ (or ./build with
# FORGE_RUN_HERE=1) and print its path.
forge_run_dir() {  # PREFIX
    local root
    if [[ -n ${FORGE_RUN_HERE:-} ]]; then forge_workdir; root=$PWD/build
    else forge_need_workspace; root=$FORGE_WORKSPACE/build; fi
    mkdir -p -- "$root"
    local new old keep=${FORGE_KEEP_RUNS:-10} runs=()
    new=$(mktemp -d "$root/$1-$(date +%Y%m%d-%H%M%S)-XXXX") || return 1
    # Home quotas are small and a simulation run is megabytes: keep only the
    # newest FORGE_KEEP_RUNS runs of this kind (0 keeps all). Only folders
    # named like the ones made here are touched; move a run elsewhere to keep it.
    if [[ $keep =~ ^[1-9][0-9]*$ ]]; then
        for old in "$root/$1-"[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-????; do
            [[ -d $old ]] && runs+=("$old")
        done
        if (( ${#runs[@]} > keep )); then
            for old in "${runs[@]:0:${#runs[@]}-keep}"; do
                [[ $old != "$new" ]] && rm -rf -- "$old"
            done
        fi
    fi
    echo "$new"
}
