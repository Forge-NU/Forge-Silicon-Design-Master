#!/usr/bin/env bash
# Check that digital/digital.f and digital/blocks agree, that every path in
# the block and integration/cosim bench filelists exists, and (unless
# --no-compile) that all blocks compile together.
# Run it before pushing; module name clashes between blocks show up here.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
repo=$forge_repo
compile=1
[[ ${1:-} == --no-compile ]] && compile=0
cd "$repo/digital"
status=0
for dir in blocks/*/; do
    [[ -d $dir ]] || continue
    name=$(basename "$dir")
    if [[ ! -f $dir/$name.f ]]; then
        echo "digital/blocks/$name has no $name.f"; status=1
    elif ! grep -qE "^-F[[:space:]]+blocks/$name/$name\.f" digital.f; then
        echo "digital/blocks/$name is not listed; add to digital.f: -F blocks/$name/$name.f"; status=1
    fi
    for f in "$dir/$name.f" "$dir/tb/tb.f"; do
        [[ -f $f ]] || continue
        python3 "$FORGE_HOME/lib/filelist.py" check "$f" || { echo "  (in digital/$f)"; status=1; }
    done
done
python3 "$FORGE_HOME/lib/filelist.py" check digital.f || status=1
# Bench filelists name shared files through the variables forge-eda sets.
export FORGE_REPO="$repo" FORGE_ANALOG="$repo/analog" FORGE_DIGITAL="$repo/digital" \
    FORGE_INTEGRATION="$repo/integration"
for f in "$repo"/integration/cosim/*/bench.f; do
    [[ -f $f ]] || continue
    python3 "$FORGE_HOME/lib/filelist.py" check "$f" || { echo "  (in ${f#"$repo/"})"; status=1; }
    # run-cosim.sh writes models.scs into the run directory.
    amscf="$(dirname "$f")/amscf.scs"
    [[ -f $amscf ]] || continue
    while read -r inc; do
        [[ $inc == models.scs ]] && continue
        inc=$(python3 -c 'import os,sys; print(os.path.expandvars(sys.argv[1]))' "$inc")
        [[ $inc == /* ]] || inc="$(dirname "$f")/$inc"
        [[ -f $inc ]] || { echo "Missing: $inc"; echo "  (included by ${amscf#"$repo/"})"; status=1; }
    done < <(sed -n 's/^[[:space:]]*include[[:space:]]*"\([^"]*\)".*/\1/p' "$amscf")
done
count=$(grep -cE '^-F' digital.f || true)
if (( status == 0 && compile && count > 0 )); then
    # The forge-eda launcher only runs in a directory inside your home.
    mkdir -p "$HOME/.cache"
    run=$(mktemp -d "$HOME/.cache/forge-check-digital-XXXXXXXX")
    if (cd "$run" && timeout 300s bash "$FORGE_HOME/bin/forge-eda" xrun -64bit -sv -compile \
          -F "$repo/digital/digital.f" >compile.log 2>&1); then
        rm -rf "$run"
    else
        echo "xrun could not compile digital.f; see $run/compile.log"
        grep -E '\*E,|\*F,' "$run/compile.log" | head -20
        status=1
    fi
fi
benches=$( (compgen -G "$repo/integration/cosim/*/bench.f" || true) | wc -l)
[[ $status == 0 ]] && echo "digital/: $count blocks OK; integration/cosim: $benches benches OK"
exit $status
