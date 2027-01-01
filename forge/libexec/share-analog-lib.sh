#!/usr/bin/env bash
# Move a Virtuoso library from your workspace into analog/libs so Git tracks
# it, and update both cds.lib files so Virtuoso finds it in its new place.
#
# Usage: forge analog share-lib [--dry-run] LIBRARY_DIR
#   e.g. forge analog share-lib ~/forge-work/myproject/adc_comparator
#
# It
#   1. refuses if the library is open in Virtuoso (clears your stale locks first),
#   2. moves LIBRARY_DIR to analog/libs/<name>,
#   3. adds "DEFINE <name> libs/<name>" to analog/cds.lib,
#   4. in the cds.lib next to the library (your workspace), removes the old
#      DEFINE line for it and adds the SOFTINCLUDE of analog/cds.lib if
#      missing; the old file is kept as cds.lib.bak-<timestamp>.
# Nothing is committed; the script prints the command that shares it.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
repo=$forge_repo
shared="$repo/analog/cds.lib"

dry=0
if [[ ${1:-} == --dry-run ]]; then dry=1; shift; fi
[[ $# == 1 ]] || { sed -n '5,6p' "$0" | sed 's/^# //' >&2; exit 2; }
run() { if (( dry )); then echo "would: $*"; else "$@"; fi; }
die() { echo "share-analog-lib: $*" >&2; exit 1; }

source "$FORGE_HOME/lib/cdslib.sh"

# A library folder has cdsinfo.tag, or .oalib when made by Stream In / DEF In.
is_lib() { [[ -f $1/cdsinfo.tag || -f $1/.oalib ]]; }

# Print "name path" for each library a cds.lib defines inside your home.
libs_in() {
    local cdslib=$1 keyword lname lpath _
    while read -r keyword lname lpath _ || [[ -n ${keyword:-} ]]; do
        [[ $keyword == DEFINE && -n ${lpath:-} ]] || continue
        lpath=$(cdslib_resolve "$lpath" "$(dirname -- "$cdslib")")
        [[ $lpath == "$HOME/"* && $lpath != */.local/share/* ]] && is_lib "$lpath" &&
            echo "  $lname    $lpath"
    done < "$cdslib"
}

src=$(realpath -e -- "$1" 2>/dev/null) || die "no such directory: $1"
if [[ ! -d $src ]] || ! is_lib "$src"; then
    msg="$src is not a Virtuoso library folder."
    up=$(dirname -- "$src")
    while [[ $up == "$HOME/"* ]] && ! is_lib "$up"; do up=$(dirname -- "$up"); done
    if [[ $up == "$HOME/"* ]]; then
        msg+=" It is inside library $(basename -- "$up"); pass the library folder:
  forge analog share-lib $up"
    elif [[ -f $src/cds.lib ]]; then
        found=$(libs_in "$src/cds.lib")
        if [[ -n $found ]]; then
            msg+=" That looks like a project folder; pass one of its libraries:
$found"
        else
            msg+=" That looks like a project folder, but its cds.lib defines no libraries of yours."
        fi
    else
        msg+=" Pass the folder named after the library (it holds the cell folders)."
    fi
    die "$msg"
fi
name=$(basename -- "$src")
dest="$repo/analog/libs/$name"
[[ $name =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] || die "library name '$name' must be letters, digits and _"
[[ $src != "$repo/"* ]] || die "$src is already inside the repository"
[[ ! -e $dest ]] || die "analog/libs/$name already exists; rename your library or pick another name"
! grep -qE "^DEFINE[[:space:]]+$name[[:space:]]" "$shared" ||
    die "analog/cds.lib already defines $name; library names must be unique across the team"

# Refuse to move a library someone has open: clear only dead sessions' locks.
(( dry )) || bash "$FORGE_HOME/libexec/clear-stale-locks.sh" "$src"
locks=$(find "$src" -type f -name '*.cdslck' | head -n 5)
if (( dry )) && [[ -n $locks ]]; then
    echo "note: lock files present; a real run clears stale ones and stops if any session is live"
elif [[ -n $locks ]]; then die "library is open in Virtuoso; close its cellviews (or Virtuoso) and rerun. Locked:
$locks"
fi

project_lib="$(dirname -- "$src")/cds.lib"

run mv -- "$src" "$dest"
if [[ ! -f $src/cdsinfo.tag && ! -f $dest/cdsinfo.tag ]]; then
    if (( dry )); then echo "would: add cdsinfo.tag (library has only .oalib)"
    else printf 'CDSLIBRARY\nDMTYPE none\nNAMESPACE LibraryUnix\n' > "$dest/cdsinfo.tag"; fi
fi
if (( dry )); then echo "would: append 'DEFINE $name libs/$name' to $shared"
else printf 'DEFINE %s libs/%s\n' "$name" "$name" >> "$shared"; fi

if [[ -f $project_lib ]]; then
    base=$(dirname -- "$project_lib")
    new=$(mktemp)
    removed=0 included=0
    ! cdslib_includes "$project_lib" "$shared" || included=1
    while IFS= read -r line || [[ -n $line ]]; do
        read -r keyword arg1 arg2 _ <<< "$line" || true
        if [[ $keyword == DEFINE && $arg1 == "$name" ]] ||
           [[ $keyword == DEFINE && -n ${arg2:-} && $(cdslib_resolve "$arg2" "$base") == "$src" ]]; then
            removed=$((removed + 1)); continue
        fi
        printf '%s\n' "$line" >> "$new"
    done < "$project_lib"
    (( included )) || printf 'SOFTINCLUDE "%s"\n' "$shared" >> "$new"
    if (( dry )); then
        echo "would: update $project_lib:"; diff "$project_lib" "$new" | sed 's/^/    /' || true
        rm -f -- "$new"
    else
        backup="$project_lib.bak-$(date +%Y%m%d-%H%M%S)"
        cp -p -- "$project_lib" "$backup"
        cat "$new" > "$project_lib"; rm -f -- "$new"
        echo "Updated $project_lib (removed $removed old DEFINE line(s)$( ((included)) || echo ', added SOFTINCLUDE')); backup: $backup"
    fi
else
    echo "Note: no cds.lib next to the library; remove any 'DEFINE $name ...' line from the cds.lib that defined it." >&2
fi

(( dry )) && exit 0
# The move is done; problems the check finds elsewhere in analog/ (an old
# tracked backup, another library) are reported, not a failure of this move.
bash "$FORGE_HOME/libexec/check-analog-libs.sh" ||
    echo "Note: $name was moved; the check above found something else to fix in analog/ (forge analog check)." >&2
cat <<EOF

Moved $name to analog/libs/$name. Restart Virtuoso (or reopen Library Manager) to see it there.
To share it with your team (the Design Hub's Share button does the same):
  forge sync share -m "Add $name library"
EOF
