# shellcheck shell=bash
# Sandbox and checks for forge/tests/test-*.sh. Each test file starts with
#     source "$(dirname -- "$0")/lib.sh"
# and ends with t_done. Run them all with: bash forge/tests/run.sh
#
# Sourcing makes a sandbox folder T=~/.cache/forge-tests-XXXXXX (inside your
# home, as forge requires; removed on exit, kept if FORGE_TEST_KEEP=1) and
# points every per-user location into it, so tests never touch your real
# registry, "forge" command, menu entries, projects or workspaces:
#   FORGE_CONFIG_DIR=$T/config  FORGE_WORK_ROOT=$T/forge-work
#   FORGE_SHIM_DIR=$T/bin       FORGE_PROJECTS_ROOT=$T/projects
#   FORGE_DESKTOP_DIR=$T/Desktop  XDG_DATA_HOME=$T/share  FORGE_EDA_STATE=$T/state
#   FORGE_PDK=none (no PDK install)
#   GIT_CONFIG_GLOBAL=$T/gitconfig (identity "Forge Test", branch main), GIT_CONFIG_NOSYSTEM=1
# Every inherited FORGE_* variable is cleared first. The current folder is $T.
#
# Variables: T (sandbox), MASTER (the master under test: this checkout),
#            FORGE_BIN ($MASTER/forge/bin/forge)
# Functions:
#   forge ARGS...              run the master's forge, as the shim would
#   t_ok DESC CMD...           check CMD succeeds (output shown on failure)
#   t_fails DESC CMD...        check CMD fails (exit status not 0)
#   t_status DESC N CMD...     check CMD exits with status N
#   t_eq DESC WANT GOT         check two strings are equal
#   t_has DESC TEXT NEEDLE     check TEXT contains NEEDLE
#   t_new_project NAME [new-project options...]
#                              make project NAME in $FORGE_PROJECTS_ROOT/NAME
#                              and set it up (--no-bootstrap --no-desktop);
#                              prints the checkout path
#   t_publish CHECKOUT         give CHECKOUT a bare origin $T/remotes/<name>.git,
#                              push main; prints the origin URL (file://...)
#   t_clone URL DIR            plain git clone (a teammate's checkout)
#   t_mock_cadence             fake Cadence tree and Motif under $T: each tool
#                              prints "MOCK <tool> <args>", "MOCK_PWD <dir>" and
#                              "MOCK_ENV project=.. repo=.. ws=.. pdk_config=.. model=..",
#                              then exits $MOCK_EXIT (default 0);
#                              exports FORGE_CADENCE_ROOT, FORGE_MOTIF_ROOT, ...
#   t_done                     print the summary; exit 1 if any check failed
# The output of the last t_ok/t_fails/t_status command is in $T/last.out.

set -uo pipefail
_t_keep=${FORGE_TEST_KEEP:-0}   # read before the FORGE_* variables are cleared
for _v in $(compgen -e); do [[ $_v == FORGE_* || $_v == _FORGE_* ]] && unset "$_v"; done
unset _v
MASTER=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
FORGE_BIN=$MASTER/forge/bin/forge
mkdir -p -- "$HOME/.cache"
T=$(mktemp -d "$HOME/.cache/forge-tests-XXXXXX")
T=$(cd -- "$T" && pwd -P)
_t_cleanup() {
    if [[ $_t_keep == 1 ]]; then echo "Sandbox kept: $T"
    else chmod -R u+w -- "$T" 2>/dev/null; rm -rf -- "$T"; fi
}
trap _t_cleanup EXIT
export FORGE_CONFIG_DIR=$T/config FORGE_WORK_ROOT=$T/forge-work FORGE_SHIM_DIR=$T/bin \
       FORGE_PROJECTS_ROOT=$T/projects FORGE_DESKTOP_DIR=$T/Desktop XDG_DATA_HOME=$T/share \
       FORGE_EDA_STATE=$T/state FORGE_PDK=none
mkdir -p -- "$FORGE_EDA_STATE"
export GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
git config --global user.name 'Forge Test'
git config --global user.email 'forge-test@example.com'
git config --global init.defaultBranch main
git config --global advice.detachedHead false
cd -- "$T"

_t_pass=0 _t_fail=0
_t_result() {  # STATUS(0=pass) DESC
    if [[ $1 == 0 ]]; then _t_pass=$((_t_pass + 1)); printf '  ok    %s\n' "$2"
    else _t_fail=$((_t_fail + 1)); printf '  FAIL  %s\n' "$2"; fi
}
_t_show() { sed -n '1,40p' "$T/last.out" | sed 's/^/        | /'; }

forge() { bash "$FORGE_BIN" "$@"; }
t_ok() {
    local desc=$1; shift
    if "$@" >"$T/last.out" 2>&1; then _t_result 0 "$desc"; else _t_result 1 "$desc (exit $?)"; _t_show; fi
}
t_fails() {
    local desc=$1; shift
    if "$@" >"$T/last.out" 2>&1; then _t_result 1 "$desc (succeeded, expected failure)"; _t_show
    else _t_result 0 "$desc"; fi
}
t_status() {
    local desc=$1 want=$2 rc=0; shift 2
    "$@" >"$T/last.out" 2>&1 || rc=$?
    if [[ $rc == "$want" ]]; then _t_result 0 "$desc"; else _t_result 1 "$desc (exit $rc, expected $want)"; _t_show; fi
}
t_eq() {
    if [[ $2 == "$3" ]]; then _t_result 0 "$1"
    else _t_result 1 "$1"; printf '        expected: %s\n        got:      %s\n' "$2" "$3"; fi
}
t_has() {
    if [[ $2 == *"$3"* ]]; then _t_result 0 "$1"
    else _t_result 1 "$1"; printf '        missing %s in:\n' "$3"; sed -n '1,20p' <<< "$2" | sed 's/^/        | /'; fi
}

t_new_project() {  # NAME [new-project options...]
    local name=$1; shift
    local dir=$FORGE_PROJECTS_ROOT/$name
    forge new-project "$name" --dir "$dir" "$@" >"$T/new-$name.out" 2>&1 ||
        { echo "t_new_project $name failed:" >&2; cat "$T/new-$name.out" >&2; return 1; }
    forge --repo "$dir" setup --no-bootstrap --no-desktop >>"$T/new-$name.out" 2>&1 ||
        { echo "setup of $name failed:" >&2; cat "$T/new-$name.out" >&2; return 1; }
    echo "$dir"
}
t_publish() {  # CHECKOUT
    local repo=$1 bare
    bare=$T/remotes/$(basename -- "$repo").git
    mkdir -p -- "$T/remotes"
    git init --quiet --bare "$bare"
    git -C "$repo" remote remove origin 2>/dev/null || true
    git -C "$repo" remote add origin "file://$bare"
    git -C "$repo" push --quiet -u origin main >/dev/null 2>&1 || { echo "push of $repo failed" >&2; return 1; }
    echo "file://$bare"
}
t_clone() { git clone --quiet -- "$1" "$2"; }

t_mock_cadence() {
    local c=$T/cadence tool path
    mkdir -p -- "$T/motif/usr/lib64" "$T/xvfb/usr/bin"
    printf 'placeholder\n' > "$T/motif/usr/lib64/libXm.so.4"
    for path in IC251/tools/dfII/bin/virtuoso IC251/tools/dfII/bin/si SPECTRE251/bin/spectre \
                DDI261/bin/genus DDI261/bin/innovus XCELIUM2603/tools/bin/xrun \
                XCELIUM2603/tools/bin/simvision CONFRML261/bin/lec PEGASUS251/bin/pegasus \
                QUANTUS261/bin/qrc; do
        mkdir -p -- "$c/$(dirname -- "$path")"
        tool=$(basename -- "$path")
        printf '%s\n' '#!/usr/bin/env bash' "echo \"MOCK $tool \$*\"" 'echo "MOCK_PWD $PWD"' \
            'echo "MOCK_ENV project=${FORGE_PROJECT-} repo=${FORGE_REPO-} ws=${FORGE_WORKSPACE-} pdk_config=${FORGE_PDK_CONFIG-unset} model=${FORGE_SKY130_MODEL-unset}"' \
            'exit ${MOCK_EXIT:-0}' > "$c/$path"
        chmod +x "$c/$path"
    done
    export FORGE_CADENCE_ROOT=$c FORGE_CADENCE_LEGACY_ROOT=$c FORGE_MOTIF_ROOT=$T/motif \
           FORGE_XVFB_ROOT=$T/xvfb FORGE_COURSE_SETUP=
}

t_done() {
    printf '%s: %d passed, %d failed\n' "$(basename -- "$0")" "$_t_pass" "$_t_fail"
    (( _t_fail == 0 ))
    exit
}
