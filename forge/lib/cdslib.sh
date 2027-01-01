# shellcheck shell=bash
# cds.lib helpers shared by the analog library scripts.

# Turn a cds.lib path (quoted, relative, $HOME or $VAR) into an absolute path.
cdslib_resolve() {
    local p=$1 base=$2 var
    p=${p%\"}; p=${p#\"}
    while [[ $p =~ \$\{?([A-Za-z_][A-Za-z0-9_]*)\}? ]]; do
        var=${BASH_REMATCH[1]}
        p=${p/"${BASH_REMATCH[0]}"/${!var:-}}
    done
    [[ $p == /* ]] || p="$base/$p"
    realpath -m -- "$p"
}

# Succeed if CDSLIB includes SHARED (an absolute path), directly or through
# the files it includes (a workspace cds.lib reaches analog/cds.lib through
# .forge/cds.lib).
cdslib_includes() {
    local cdslib=$1 shared=$2 depth=${3:-0} keyword arg target _
    (( depth < 8 )) || return 1
    [[ -r $cdslib ]] || return 1
    while read -r keyword arg _ || [[ -n ${keyword:-} ]]; do
        [[ $keyword == SOFTINCLUDE || $keyword == INCLUDE ]] || continue
        target=$(cdslib_resolve "$arg" "$(dirname -- "$cdslib")")
        [[ $target == "$shared" ]] && return 0
        cdslib_includes "$target" "$shared" $((depth + 1)) && return 0
    done < "$cdslib"
    return 1
}
