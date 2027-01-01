#!/usr/bin/env bash
# Create a new project repository, or add an area to the selected project.
#
# Usage: forge new-project NAME [--dir DIR] [--title TEXT] [--analog] [--digital] [--remote URL]
#        forge enable analog|digital
#
#   NAME       short id: lower-case letters, digits, - and _ (e.g. caesar).
#              Members' workspaces are named after it: ~/forge-work/NAME.
#   --dir      the new repository's folder (must not exist, or be empty);
#              default ~/projects/NAME
#   --title    shown in the Forge Silicon Design Hub; default NAME
#   --analog   Virtuoso libraries shared through analog/libs (and analog/claims)
#   --digital  RTL blocks, filelists and the Genus flow in digital/
#              With neither flag, both areas are added. integration/ (chip
#              top, and co-simulation when both areas exist) is always added.
#   --remote   add it as "origin" (an empty repository you made on GitHub);
#              nothing is pushed
#
# The new repository holds design data only: forge.conf, the chosen areas
# from forge/skel, docs/, README.md, .gitignore and .gitattributes. It is
# "git init"-ed on branch main with one commit. The Forge tools stay in the
# master; projects never carry a copy.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
skel=$FORGE_HOME/skel
usage() { sed -n '4,5p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

add_area() {  # REPO AREA: copy forge/skel/AREA into the checkout, never overwriting
    local repo=$1 area=$2
    if [[ -d $repo/$area ]]; then echo "$area/ already present"; return; fi
    cp -R -- "$skel/$area" "$repo/$area"
    echo "Added $area/"
}

if [[ ${1:-} == --enable ]]; then
    shift
    [[ $# == 1 && $1 =~ ^(analog|digital)$ ]] || { echo 'Usage: forge enable analog|digital' >&2; exit 2; }
    forge_need_repo
    add_area "$forge_repo" "$1"
    add_area "$forge_repo" integration
    echo "Next: forge setup   (updates your workspace), then commit $1/ and share it."
    exit 0
fi

[[ $# -ge 1 && $1 != -* ]] || usage
name=$1; shift
title=$name want=() dir='' remote=''
while [[ $# -gt 0 ]]; do
    case $1 in
      --title) [[ $# -ge 2 ]] || usage; title=$2; shift 2;;
      --dir) [[ $# -ge 2 ]] || usage; dir=$2; shift 2;;
      --remote) [[ $# -ge 2 ]] || usage; remote=$2; shift 2;;
      --analog) want+=(analog); shift;;
      --digital) want+=(digital); shift;;
      *) forge_warn "unknown option: $1"; usage;;
    esac
done
[[ ${#want[@]} -gt 0 ]] || want=(analog digital)
[[ $name =~ ^[a-z][a-z0-9_-]{1,31}$ ]] || forge_die "project name must be 2-32 lower-case letters, digits, - or _, starting with a letter: $name"
[[ -n $title && $title != *[\"\`\$\\\|\&]* ]] || forge_die 'title must not be empty or contain quotes, backquotes, $, \, | or &'
dir=$(realpath -m -- "${dir:-$FORGE_PROJECTS_ROOT/$name}")
forge_home_path "$dir"
[[ $dir != "$FORGE_MASTER" && $dir != "$FORGE_MASTER/"* ]] || forge_die "make the project outside the Forge tools folder: $dir"
if [[ -e $dir ]]; then
    [[ -d $dir && -z $(ls -A -- "$dir") ]] || forge_die "$dir already exists and is not empty; choose another folder with --dir."
fi
d=$(dirname -- "$dir")
while [[ $d != / ]]; do
    forge_is_checkout "$d" && forge_die "$dir is inside the project checkout $d; make it elsewhere."
    d=$(dirname -- "$d")
done
git_name=$(git config user.name || true) git_email=$(git config user.email || true)
[[ -n $git_name && -n $git_email ]] || forge_die 'set your Git name and email first (they go in the first commit):
  git config --global user.name "Your Name"
  git config --global user.email you@northeastern.edu'

mkdir -p -- "$dir"
cd -- "$dir"
cat > forge.conf <<EOF
# Project settings, committed and shared by every member. Bash syntax.
# Per-person overrides go in config/local.sh (this checkout; see
# config/local.example.sh) or ~/.config/forge-silicon/config.sh (all your
# projects). Names and defaults: forge/lib/defaults.sh in the Forge tools.
FORGE_PROJECT=$name
FORGE_TITLE="$title"

# Oldest Forge tools version this project works with; members with older
# tools are told to run "forge update-tools". Record it at tapeout.
# FORGE_MASTER_MIN=$(_forge_vbase "$FORGE_VERSION")

# Pin tool releases and the PDK here when this project must not follow the
# Forge defaults, for example:
# FORGE_VIRTUOSO_RELEASE=IC251
# FORGE_PDK=sky130_0.1.0_scl_9T_0.1.2
EOF
cp -- "$skel/gitignore" .gitignore
cp -- "$skel/gitattributes" .gitattributes
cp -R -- "$skel/config" config
cp -R -- "$skel/docs" docs
for area in "${want[@]}"; do add_area "$dir" "$area"; done
add_area "$dir" integration

areas_md=''
[[ -d analog ]] && areas_md+="- [analog/](analog/README.md): shared Virtuoso libraries"$'\n'
[[ -d digital ]] && areas_md+="- [digital/](digital/README.md): RTL blocks, filelists, synthesis flow"$'\n'
cosim=''
[[ ! -d analog || ! -d digital ]] || cosim=' and analog/digital co-simulation'
areas_md+="- [integration/](integration/README.md): chip top level$cosim"$'\n'
sed -e "s|@TITLE@|$title|g" -e "s|@NAME@|$name|g" "$skel/README.project.md" |
    awk -v areas="$areas_md" '{ if ($0 == "@AREAS@") printf "%s", areas; else print }' > README.md

git init --quiet --initial-branch=main
git add -A
git commit --quiet -m "Create project $name with Forge Silicon tools $FORGE_VERSION"
[[ -z $remote ]] || git remote add origin "$remote"
created=()
for a in analog digital integration; do [[ ! -d $a ]] || created+=("$a"); done
echo "Created project $name in $dir with: ${created[*]}"
cat <<EOF

Next:
  1. Edit README.md (goals, people, block owners), review forge.conf, commit.
$( if [[ -n $remote ]]; then echo "  2. Publish it:  cd $dir && git push -u origin main"
   else echo "  2. Make an empty repository in the Forge-NU organization on GitHub, then:
       cd $dir && git remote add origin <its URL> && git push -u origin main"; fi )
  3. Ask an admin to add it to the project catalog (docs/starting-a-project.md).
  4. Set it up for yourself:  forge --repo $dir setup
EOF
