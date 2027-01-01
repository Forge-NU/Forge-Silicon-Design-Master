#!/usr/bin/env bash
# forge join: clone a Forge project and set it up for you, in one step.
#
# Usage: forge join NAME|URL [--dir DIR] [--no-bootstrap] [--no-desktop]
#   NAME   a project from the catalog (forge catalog lists them)
#   URL    any project repository's clone URL
#   --dir  where to clone it; default ~/projects/<name>
# Then runs "forge setup" for the new checkout. If DIR is already a clone of
# the same repository, it is set up again instead of cloned. Progress goes to
# stderr; the last line on stdout is the checkout folder.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
usage() { sed -n '4,7p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
target='' dir='' setup_args=()
while [[ $# -gt 0 ]]; do
    case $1 in
      --dir) [[ $# -ge 2 ]] || usage; dir=$2; shift 2;;
      --no-bootstrap|--no-desktop) setup_args+=("$1"); shift;;
      -h|--help) usage;;
      -*) forge_warn "unknown option: $1"; usage;;
      *) [[ -z $target ]] || usage; target=$1; shift;;
    esac
done
[[ -n $target ]] || usage

name='' url=''
if [[ $target =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    # A catalog name.
    if [[ -f $FORGE_CATALOG ]]; then
        line=$(awk -F '\t' -v n="$target" '$0 !~ /^[[:space:]]*#/ && $1 == n' "$FORGE_CATALOG" | head -n 1)
    else
        line=''
    fi
    [[ -n $line ]] || forge_die "no project named $target in the catalog. See the list with: forge catalog
(or give the repository's clone URL instead)"
    name=$target url=$(cut -f 3 <<< "$line")
    [[ -n $url ]] || forge_die "the catalog has no clone URL for $target; ask an admin."
    [[ $(cut -f 5 <<< "$line") != archived ]] || forge_warn "$target is archived; cloning it anyway."
else
    url=$target
    name=$(basename -- "${url%/}"); name=${name%.git}
    [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || forge_die "that does not look like a repository URL: $url"
fi

dir=${dir:-$FORGE_PROJECTS_ROOT/$name}
dir=$(realpath -m -- "$dir")
forge_home_path "$dir"
[[ $dir != "$FORGE_MASTER" && $dir != "$FORGE_MASTER/"* ]] || forge_die "do not clone projects inside the Forge tools folder: $dir"

if [[ -e $dir ]]; then
    existing=$(git -C "$dir" remote get-url origin 2>/dev/null || true)
    if [[ -d $dir/.git && $existing == "$url" ]]; then
        echo "$dir is already a clone of $url; setting it up again." >&2
    elif [[ -d $dir && -z $(ls -A -- "$dir") ]]; then
        rmdir -- "$dir"
    else
        forge_die "$dir already exists and is not a clone of $url. Choose another folder with --dir."
    fi
fi
if [[ ! -e $dir ]]; then
    mkdir -p -- "$(dirname -- "$dir")"
    echo "Cloning $url into $dir ..." >&2
    # Never wait for a password prompt nobody can see (the app has no terminal).
    if ! GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=${GIT_SSH_COMMAND:-ssh -o BatchMode=yes} \
         git clone --quiet -- "$url" "$dir" >&2; then
        forge_die "could not clone $url. For a private repository, set up GitHub access first: forge github-ssh"
    fi
fi
forge_is_checkout "$dir" ||
    forge_die "$dir was cloned but is not a Forge project (no forge.conf with FORGE_PROJECT). Remove it if it was a mistake."
echo "Setting up $dir (the first time can take a few minutes) ..." >&2
bash "$FORGE_HOME/bin/forge" --repo "$dir" setup ${setup_args[@]+"${setup_args[@]}"} >&2 ||
    forge_die "the project was cloned to $dir but setup failed (see above). Fix it, then run: forge --repo $dir setup"
echo "$dir"
