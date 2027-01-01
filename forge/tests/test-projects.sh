#!/usr/bin/env bash
# Projects and the master: new-project, setup, registry and list --json,
# project selection, env-leak protection, catalog and join, install and the
# shim, desktop entries, update-tools, FORGE_MASTER_MIN. Sandboxed (lib.sh).
source "$(dirname -- "$0")/lib.sh"
json() {  # PYTHON-EXPRESSION on stdin's JSON as "d"
    /usr/bin/python3 -c 'import json, sys; d = json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"
}
t_mock_cadence
export PATH=/usr/bin:/bin   # no site Cadence tools on PATH: only the mock tree

echo '-- new-project'
alpha=$(t_new_project alpha --title 'Alpha Chip') || exit 1
beta=$(t_new_project beta --digital) || exit 1
for f in forge.conf README.md .gitignore .gitattributes config/local.example.sh docs \
         analog/cds.lib analog/libs analog/claims digital/digital.f integration; do
    t_ok "alpha has $f" test -e "$alpha/$f"
done
t_ok 'project repos carry no forge/ folder' test ! -e "$alpha/forge"
t_ok 'beta (--digital) has digital/ and integration/' test -d "$beta/digital" -a -d "$beta/integration"
t_ok 'beta (--digital) has no analog/' test ! -e "$beta/analog"
t_eq 'new project is on branch main' main "$(git -C "$alpha" rev-parse --abbrev-ref HEAD)"
t_eq 'new project has exactly one commit' 1 "$(git -C "$alpha" rev-list --count HEAD)"
t_eq 'new project tree is clean after setup' '' "$(git -C "$alpha" status --porcelain)"
t_has 'README names the project' "$(cat "$alpha/README.md")" '# Alpha Chip'
t_has 'forge.conf sets the project' "$(cat "$alpha/forge.conf")" 'FORGE_PROJECT=alpha'
t_ok 'new-project --remote adds origin' forge new-project gamma --dir "$T/lead/gamma" --remote 'git@github.com:Forge-NU/gamma.git'
t_eq 'origin is the given URL' 'git@github.com:Forge-NU/gamma.git' "$(git -C "$T/lead/gamma" remote get-url origin)"
t_fails 'new-project refuses a non-empty folder' forge new-project zeta --dir "$alpha/digital"
t_fails 'new-project refuses a folder inside a checkout' forge new-project zeta --dir "$alpha/sub/zeta"
t_fails 'new-project refuses a bad name' forge new-project 'Bad Name' --dir "$T/lead/bad"
t_fails 'new-project refuses a folder inside the master' forge new-project zeta --dir "$MASTER/zeta"

echo '-- setup and registry'
reg=$FORGE_CONFIG_DIR/projects.tsv
t_eq 'registry has two checkouts' 2 "$(wc -l < "$reg")"
t_eq 'alpha workspace' "$FORGE_WORK_ROOT/alpha" "$(awk -F '\t' '$1 == "alpha" { print $4 }' "$reg")"
t_ok 'alpha workspace cds.lib includes analog/cds.lib' grep -qF "$alpha/analog/cds.lib" "$FORGE_WORK_ROOT/alpha/.forge/cds.lib"
t_fails 'beta workspace cds.lib has no analog include' grep -q 'analog/cds.lib' "$FORGE_WORK_ROOT/beta/.forge/cds.lib"
t_eq 'workspace records its checkout' "$alpha" "$(cat "$FORGE_WORK_ROOT/alpha/.forge/repo")"
t_has 'workspace launch.sh runs the master forge for this checkout' "$(cat "$FORGE_WORK_ROOT/alpha/launch.sh")" "$FORGE_BIN --repo $alpha launch"
t_ok 'setup again keeps the workspace' forge --repo "$alpha" setup --no-bootstrap --no-desktop
t_eq 'still two checkouts' 2 "$(wc -l < "$reg")"
t_eq 'setup recorded the master' "$MASTER" "$(cat "$FORGE_CONFIG_DIR/master")"
t_ok 'setup installed the shim' grep -q forge-silicon-shim "$FORGE_SHIM_DIR/forge"
t_clone "$alpha" "$T/other/alpha" >/dev/null 2>&1
t_ok 'second checkout of alpha sets up' forge --repo "$T/other/alpha" setup --no-bootstrap --no-desktop
t_eq 'second checkout gets workspace alpha-2' "$FORGE_WORK_ROOT/alpha-2" "$(awk -F '\t' -v r="$T/other/alpha" '$3 == r { print $4 }' "$reg")"
out=$(forge list --json)
t_eq 'list --json lists three checkouts' 3 "$(json 'len(d)' <<< "$out")"
t_eq 'list --json areas of beta' "['digital', 'integration']" "$(json '[p["areas"] for p in d if p["project"] == "beta"][0]' <<< "$out")"
t_eq 'list --json all exist' True "$(json 'all(p["exists"] for p in d)' <<< "$out")"
t_eq 'list --json keys' "['areas', 'checkout', 'exists', 'project', 'title', 'workspace']" "$(json 'sorted(d[0])' <<< "$out")"
t_has 'list (text)' "$(forge list)" 'Alpha Chip'
t_ok 'enable analog in beta' forge --repo "$beta" enable analog
t_ok 'beta now has analog/claims' test -d "$beta/analog/claims"
t_ok 'setup after enable' forge --repo "$beta" setup --no-bootstrap --no-desktop
t_ok 'beta workspace now includes analog/cds.lib' grep -qF "$beta/analog/cds.lib" "$FORGE_WORK_ROOT/beta/.forge/cds.lib"
git -C "$beta" add -A && git -C "$beta" commit -qm 'Enable analog'

echo '-- project selection'
info() { forge "$@" info 2>&1 | awk '$1 == "project" { print $2 }'; }
t_eq 'inside a checkout subfolder' alpha "$(cd "$alpha/digital" && info)"
t_eq 'inside a workspace subfolder' beta "$(cd "$FORGE_WORK_ROOT/beta/build" && info)"
t_eq 'inside the second checkout' alpha "$(cd "$T/other/alpha" && info)"
t_eq '--project from outside' beta "$(info --project beta)"
t_eq '--repo from outside' beta "$(info --repo "$beta")"
t_eq '--repo with a workspace folder' alpha "$(info --repo "$FORGE_WORK_ROOT/alpha")"
t_eq '--project wins over the current folder' beta "$(cd "$alpha" && info --project beta)"
t_eq 'no project outside with several' '(none' "$(info)"
t_fails 'a project command refuses when ambiguous' forge launch xrun
t_has 'refusal lists the projects' "$(cat "$T/last.out")" 'beta'
t_has 'refusal explains --project' "$(cat "$T/last.out")" '--project NAME'
t_fails 'setup refuses when ambiguous' forge setup --no-bootstrap
t_fails '--project with two checkouts refuses' forge --project alpha info
t_has '... and lists both' "$(cat "$T/last.out")" "$T/other/alpha"
t_fails '--project unknown refuses' forge --project nope info
t_fails '--repo of a non-project folder refuses' forge --repo "$T" info
for c in help version list catalog; do t_ok "$c works with no project selected" forge "$c"; done
mkdir -p "$T/one"
awk -F '\t' '$1 == "beta"' "$reg" > "$T/one/projects.tsv"
t_eq 'the only registered checkout is chosen' beta "$(FORGE_CONFIG_DIR=$T/one info)"
t_ok 'launch runs in the workspace' forge --project beta launch xrun -version
t_has 'launch ran the mock in beta workspace' "$(cat "$T/last.out")" "MOCK_PWD $FORGE_WORK_ROOT/beta"
t_has 'launch passed the arguments' "$(cat "$T/last.out")" 'MOCK xrun -version'

echo '-- environment from another checkout does not leak'
alpha_env=(FORGE_ACTIVE_REPO="$alpha" FORGE_REPO="$alpha" FORGE_PROJECT=alpha FORGE_TITLE='Alpha Chip'
           FORGE_WORKSPACE="$FORGE_WORK_ROOT/alpha" FORGE_PDK_ENV="$FORGE_WORK_ROOT/alpha/.forge/env.sh"
           FORGE_PDK_CONFIG=/alpha/pdk.tcl FORGE_SKY130_MODEL=/alpha/models.scs _FORGE_SELECTED="$alpha")
out=$(cd "$beta" && env "${alpha_env[@]}" bash "$FORGE_BIN" launch xrun 2>&1)
t_has 'project and workspace come from beta' "$out" "project=beta repo=$beta ws=$FORGE_WORK_ROOT/beta"
t_has "alpha's PDK profile variables are dropped" "$out" 'pdk_config=unset model=unset'
out=$(cd "$beta" && env FORGE_ACTIVE_REPO="$beta" FORGE_SKY130_MODEL=/mine.scs bash "$FORGE_BIN" launch xrun 2>&1)
t_has "the same checkout's overrides are kept" "$out" 'model=/mine.scs'
out=$(cd "$T" && env "${alpha_env[@]}" bash "$FORGE_BIN" --project beta launch xrun 2>&1)
t_has 'an inherited selection is ignored by forge' "$out" "repo=$beta"

echo '-- FORGE_MASTER_MIN'
t_has 'warns when the tools are older' "$(FORGE_MASTER_MIN=99.0.0 forge --repo "$beta" version 2>&1)" 'needs Forge tools 99.0.0'
t_eq 'silent when new enough' '' "$(FORGE_MASTER_MIN=0.0.1 forge --repo "$beta" version 2>&1 >/dev/null)"
echo 'FORGE_MASTER_MIN=99.1.0' >> "$beta/config/local.sh"
t_has 'read from the project settings' "$(forge --repo "$beta" version 2>&1)" '99.1.0'
rm -f "$beta/config/local.sh"

echo '-- catalog and join'
delta=$T/lead/delta
forge new-project delta --dir "$delta" --title 'Delta' --analog >/dev/null 2>&1
delta_url=$(t_publish "$delta")
eps=$T/lead/epsilon
forge new-project epsilon --dir "$eps" --digital >/dev/null 2>&1
eps_url=$(t_publish "$eps")
printf '# test catalog\n\n' > "$T/catalog.tsv"
printf 'delta\tDelta Chip\t%s\tanalog,integration\tactive\n' "$delta_url" >> "$T/catalog.tsv"
printf 'old\tOld Chip\tfile:///nonexistent.git\tdigital\tarchived\n' >> "$T/catalog.tsv"
export FORGE_CATALOG=$T/catalog.tsv
out=$(forge catalog --json)
t_eq 'catalog --json entries' "['delta', 'old']" "$(json '[p["name"] for p in d]' <<< "$out")"
t_eq 'catalog --json areas' "['analog', 'integration']" "$(json 'd[0]["areas"]' <<< "$out")"
t_eq 'catalog --json not joined yet' False "$(json 'd[0]["joined"]' <<< "$out")"
t_eq 'catalog --json status' archived "$(json 'd[1]["status"]' <<< "$out")"
t_eq 'catalog --json keys' "['areas', 'joined', 'name', 'status', 'title', 'url']" "$(json 'sorted(d[0])' <<< "$out")"
out=$(cd "$T" && forge join delta --no-bootstrap --no-desktop 2>"$T/join.err")
t_eq 'join by name prints only the checkout path on stdout' "$FORGE_PROJECTS_ROOT/delta" "$out"
t_ok 'joined checkout is registered' grep -qF "$FORGE_PROJECTS_ROOT/delta" "$reg"
t_ok 'joined checkout has a workspace' test -f "$FORGE_WORK_ROOT/delta/.forge/repo"
t_eq 'catalog shows it joined' True "$(forge catalog --json | json 'd[0]["joined"]')"
t_ok 'join again sets the same clone up again' forge join delta --no-bootstrap --no-desktop
out=$(forge join "$eps_url" --dir "$T/mine/eps" --no-bootstrap --no-desktop 2>/dev/null)
t_eq 'join by URL with --dir' "$T/mine/eps" "$(tail -n 1 <<< "$out")"
t_eq 'joined by URL: project selected inside it' epsilon "$(cd "$T/mine/eps" && info)"
t_fails 'join of an unknown name refuses' forge join nosuch --no-bootstrap --no-desktop
t_fails 'join into a used folder refuses' forge join delta --dir "$alpha" --no-bootstrap --no-desktop
unset FORGE_CATALOG

echo '-- install, shim and desktop entries'
t_ok 'forge install' forge install --no-bootstrap
t_eq 'install recorded this master' "$MASTER" "$(cat "$FORGE_CONFIG_DIR/master")"
t_eq 'shim runs the recorded master' "$(cat "$MASTER/forge/VERSION")" "$("$FORGE_SHIM_DIR/forge" version)"
t_eq 'shim keeps the project selection' beta "$(cd "$beta/digital" && "$FORGE_SHIM_DIR/forge" info | awk '$1 == "project" { print $2 }')"
apps=$XDG_DATA_HOME/applications
t_ok 'launcher entry written' test -f "$apps/forge-silicon.desktop"
t_has 'launcher runs the shim' "$(grep '^Exec=' "$apps/forge-silicon.desktop")" "\"$FORGE_SHIM_DIR/forge\" gui"
n_virt=$(ls "$apps" | grep -c -- '-virtuoso.desktop$')
t_eq 'one Virtuoso entry per analog checkout (alpha x2, beta, delta)' 4 "$n_virt"
t_has 'Virtuoso entry selects its checkout' "$(cat "$apps"/forge-silicon-alpha-*-virtuoso.desktop)" "--repo \"$alpha\" launch --gui virtuoso"
t_fails 'no Virtuoso entry for a digital-only project' ls "$apps"/forge-silicon-epsilon-*
t_ok 'desktop --remove' forge desktop --remove
t_fails 'entries removed' ls "$apps"/forge-silicon*.desktop
rm -f "$FORGE_SHIM_DIR/forge"
t_fails 'shim missing master explains' env FORGE_MASTER="$T/nowhere" bash "$MASTER/forge/share/forge-shim.sh" version
t_has '... with the install command' "$(cat "$T/last.out")" 'install.sh'

echo '-- update-tools and install.sh'
src=$T/master-src
mkdir -p "$src"
# The files Git tracks or would track (not vendor/, not ignored local folders).
git -C "$MASTER" ls-files -z --cached --others --exclude-standard | grep -zv '^vendor/' |
    tar -C "$MASTER" --null --ignore-failed-read -T - -cf - 2>/dev/null | tar -C "$src" -xf -
git -C "$src" init --quiet && git -C "$src" add -A && git -C "$src" commit --quiet -m 'master'
git clone --quiet --bare "$src" "$T/master.git"
git -C "$src" remote add origin "file://$T/master.git" && git -C "$src" fetch --quiet origin
git -C "$src" branch --quiet -u origin/main
git clone --quiet "file://$T/master.git" "$T/mclone"
t_status 'update-tools --check: up to date' 0 bash "$T/mclone/forge/bin/forge" update-tools --check
echo 9.9.9 > "$src/forge/VERSION"
git -C "$src" commit --quiet -am 'Release 9.9.9' && git -C "$src" push --quiet origin main
t_status 'update-tools --check: update available (exit 10)' 10 bash "$T/mclone/forge/bin/forge" update-tools --check
t_eq '--check prints the new version on stdout' 9.9.9 "$(bash "$T/mclone/forge/bin/forge" update-tools --check 2>/dev/null)"
t_ok 'update-tools fast-forwards' bash "$T/mclone/forge/bin/forge" update-tools
t_eq 'new version in place' 9.9.9 "$(bash "$T/mclone/forge/bin/forge" version)"
t_status 'update-tools --check: up to date again' 0 bash "$T/mclone/forge/bin/forge" update-tools --check
echo '# local edit' >> "$T/mclone/forge/lib/defaults.sh"
echo 9.9.10 > "$src/forge/VERSION"
git -C "$src" commit --quiet -am 'Release 9.9.10' && git -C "$src" push --quiet origin main
t_fails 'update-tools refuses over local edits' bash "$T/mclone/forge/bin/forge" update-tools
git -C "$T/mclone" checkout --quiet -- forge/lib/defaults.sh
t_ok 'bash install.sh from a clone' bash "$T/mclone/install.sh" --no-bootstrap --no-desktop
t_eq '... records that clone as the master' "$T/mclone" "$(cat "$FORGE_CONFIG_DIR/master")"
t_eq '... and the shim runs it' 9.9.9 "$("$FORGE_SHIM_DIR/forge" version)"
inst=$T/share/forge-silicon/master
t_ok 'install.sh piped to bash clones the master' \
    env FORGE_MASTER_URL="file://$T/master.git" bash -s -- --no-bootstrap --no-desktop < "$T/mclone/install.sh"
t_eq '... into ~/.local/share/forge-silicon/master (XDG_DATA_HOME)' "$inst" "$(cat "$FORGE_CONFIG_DIR/master")"
t_eq '... at the newest version' 9.9.10 "$("$FORGE_SHIM_DIR/forge" version)"
t_ok 'piped install.sh again updates in place' \
    env FORGE_MASTER_URL="file://$T/master.git" bash -s -- --no-bootstrap --no-desktop < "$T/mclone/install.sh"
t_has '... saying so' "$(cat "$T/last.out")" 'Updating the Forge tools'

echo '-- analog check: libraries, tracked locks and Virtuoso backups'
mkdir -p "$alpha/analog/libs/ChkLib/inv/schematic"
printf 'CDSLIBRARY\n' > "$alpha/analog/libs/ChkLib/cdsinfo.tag"
printf 'OA' > "$alpha/analog/libs/ChkLib/inv/schematic/sch.oa"
printf 'OA-old' > "$alpha/analog/libs/ChkLib/inv/schematic/sch.oa-"
echo 'DEFINE ChkLib libs/ChkLib' >> "$alpha/analog/cds.lib"
t_ok 'skel .gitignore ignores .oa- backups' git -C "$alpha" check-ignore -q analog/libs/ChkLib/inv/schematic/sch.oa-
t_ok 'analog check passes with the library listed' forge --repo "$alpha" analog check
git -C "$alpha" add -f analog/libs/ChkLib/inv/schematic/sch.oa-
t_fails 'analog check fails on a tracked .oa- backup' forge --repo "$alpha" analog check
t_has 'and names it' "$(cat "$T/last.out")" 'sch.oa-'
git -C "$alpha" rm -q --cached analog/libs/ChkLib/inv/schematic/sch.oa-

echo '-- run folders: only the newest FORGE_KEEP_RUNS of a kind are kept'
mkdir -p "$T/runs/build" "$T/runs/build/sim-x-keepme" "$T/runs/build/sim-x_y-20260101-000001-zzzz"
for i in 01 02 03 04 05; do mkdir "$T/runs/build/sim-x-20260101-0000$i-ab$i"; done
new=$(cd "$T/runs" && FORGE_RUN_HERE=1 FORGE_KEEP_RUNS=3 bash -c "source '$MASTER/forge/lib/common.sh'; forge_run_dir sim-x")
t_ok 'the new run folder exists' test -d "$new"
want=$(printf '%s\n' sim-x-20260101-000004-ab04 sim-x-20260101-000005-ab05 "$(basename -- "$new")" \
       sim-x-keepme sim-x_y-20260101-000001-zzzz | LC_ALL=C sort | tr '\n' ' ')
t_eq 'newest 3 sim-x runs kept, others untouched' "$want" \
  "$(ls -1 "$T/runs/build" | LC_ALL=C sort | tr '\n' ' ')"

echo '-- doctor: home quota (fake quota -w output; grace column filled when over)'
fakeq() {  # FILE LINE: a fake "quota -w"
    printf '#!/bin/sh\necho "Disk quotas for user x:"\necho "  Filesystem blocks quota limit grace files quota limit grace"\necho "%s"\n' "$2" > "$1"
}
fakeq "$T/q95.sh" 'nfs:/home 970000 1000000 1100000 500 100000 110000'
fakeq "$T/qover.sh" 'nfs:/home 1050000* 1000000 1100000 6days 500 100000 110000'
fakeq "$T/q50.sh" 'nfs:/home 500000 1000000 1100000 500 100000 110000'
out=$(FORGE_QUOTA_CMD="sh $T/q95.sh" forge --repo "$alpha" doctor 2>&1)
t_has 'doctor fails at 97% of the quota' "$out" 'FAIL  home is 97% full'
out=$(FORGE_QUOTA_CMD="sh $T/qover.sh" forge --repo "$alpha" doctor 2>&1)
t_has 'doctor reads an over-quota line (grace filled)' "$out" 'FAIL  home is 105% full'
out=$(FORGE_QUOTA_CMD="sh $T/q50.sh" forge --repo "$alpha" doctor 2>&1)
t_has 'doctor is fine at 50%' "$out" 'ok    home quota: 50% used'

echo '-- doctor without a project'
out=$(cd "$T" && forge doctor 2>&1)
t_has 'doctor runs account checks only' "$out" 'no project selected'

t_done
