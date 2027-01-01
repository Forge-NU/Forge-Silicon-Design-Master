#!/usr/bin/env bash
# forge doctor: check this account, the Forge tools, and the selected
# project's checkout and workspace (account checks only when no project is
# selected). Read-only.
#
# Usage: forge doctor [--run]
#   --run   also start each relevant tool once on a tiny input (a few minutes):
#           Spectre, Xcelium, and Genus/Innovus for digital projects or a
#           headless Virtuoso library check for analog projects.
set -uo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
run=0
[[ ${1:-} == --run ]] && run=1
fails=0 warns=0
ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf '  WARN  %s\n' "$*"; warns=$((warns + 1)); }
bad()  { printf '  FAIL  %s\n' "$*"; fails=$((fails + 1)); }
section() { printf '\n%s\n' "$*"; }

section "Forge tools"
ok "version $FORGE_VERSION in $FORGE_MASTER"
recorded=$(head -n 1 -- "$FORGE_CONFIG_DIR/master" 2>/dev/null || true)
if [[ -z $recorded ]]; then warn 'no master recorded for the forge command; run: forge install'
elif [[ $recorded != "$FORGE_MASTER" ]]; then warn "the forge command uses $recorded, not these tools ($FORGE_MASTER)"; fi

section "Project"
if [[ -z $forge_repo ]]; then
    warn "no project selected, so only account checks run. ${_forge_select_reason:-Use --project NAME.}"
else
    ok "$FORGE_TITLE ($FORGE_PROJECT) at $forge_repo; areas: $(forge_areas)"
    forge_has_area analog || forge_has_area digital || warn 'no analog/ or digital/ area; add one with: forge enable analog|digital'
fi

section "Workspace"
if [[ -z $forge_repo ]]; then
    :
elif [[ -z $FORGE_WORKSPACE ]]; then
    bad 'no workspace registered for this checkout; run: forge setup'
elif [[ ! -d $FORGE_WORKSPACE ]]; then
    bad "workspace missing: $FORGE_WORKSPACE; run: forge setup"
else
    ok "workspace $FORGE_WORKSPACE"
    [[ $(cat "$FORGE_WORKSPACE/.forge/repo" 2>/dev/null) == "$forge_repo" ]] ||
        bad 'workspace points at a different checkout; run: forge setup'
    grep -qF "$FORGE_WORKSPACE/.forge/cds.lib" "$FORGE_WORKSPACE/cds.lib" 2>/dev/null ||
        bad 'workspace cds.lib does not load .forge/cds.lib; run: forge setup'
    if forge_has_area analog && ! grep -qF "$forge_repo/analog/cds.lib" "$FORGE_WORKSPACE/.forge/cds.lib" 2>/dev/null; then
        bad 'workspace does not load analog/cds.lib (area added after setup?); run: forge setup'
    fi
fi
if [[ -s $FORGE_REGISTRY ]]; then
    while IFS=$'\t' read -r name _ repo _; do
        [[ -d $repo ]] || warn "registered checkout of $name is gone: $repo (rerun forge setup elsewhere, or delete its line in $FORGE_REGISTRY)"
    done < "$FORGE_REGISTRY"
    n=$(wc -l < "$FORGE_REGISTRY")
    (( n > 1 )) && ok "$n checkouts registered (forge list)"
fi
case ":$PATH:" in
  *":$FORGE_SHIM_DIR:"*) [[ -x $FORGE_SHIM_DIR/forge ]] && ok "forge command: $FORGE_SHIM_DIR/forge" ||
                          warn 'forge command not installed; run: forge setup';;
  *) warn "$FORGE_SHIM_DIR is not on PATH; use bash $FORGE_HOME/bin/forge";;
esac

section "Host and tools"
if [[ -r /etc/os-release ]]; then
    (source /etc/os-release; [[ $ID == rocky && $VERSION_ID == 8* ]]) && ok "$(hostname -s), Rocky Linux 8" ||
        warn "$(hostname -s) is not Rocky Linux 8; the defaults target COE VLAB"
fi
# Home quota: a Virtuoso save or a Git pull that hits the limit can leave a
# cell or the checkout half written. quota -w: fs blocks quota limit [grace]
# files quota limit [grace], 1 KB blocks; grace is blank until over quota.
while read -r fs used soft files fsoft; do
    [[ $soft =~ ^[0-9]+$ && $soft -gt 0 ]] || continue
    pct=$((used * 100 / soft)) fpct=0
    [[ $fsoft =~ ^[0-9]+$ && $fsoft -gt 0 ]] && fpct=$((files * 100 / fsoft))
    msg="home is $pct% full ($((used / 1024)) MB of $((soft / 1024)) MB on $fs)"
    hint='free space before working: old tool runs in ~/forge-work/*/build, ~/.cache, old checkouts'
    if (( pct >= 95 )); then bad "$msg: a Virtuoso save that hits the limit can corrupt a cell; $hint"
    elif (( pct >= 85 )); then warn "$msg; $hint"
    else ok "home quota: $pct% used"; fi
    (( fpct >= 90 )) && warn "home has $files files, $fpct% of the $fsoft-file quota; $hint"
done < <(${FORGE_QUOTA_CMD:-quota -w} 2>/dev/null | awk '$2 ~ /^[0-9]+\*?$/ && $3 ~ /^[0-9]+$/ {
    gsub(/\*/, "", $2); f = ($5 ~ /^[0-9]+\*?$/) ? 5 : 6; gsub(/\*/, "", $f)
    print $1, $2, $3, $f, $(f + 1) }')
[[ -d $FORGE_CADENCE_ROOT ]] && ok "Cadence tree $FORGE_CADENCE_ROOT" || bad "Cadence tree missing: $FORGE_CADENCE_ROOT"
check_rel() {  # LABEL PATH
    [[ -e $2 ]] && ok "$1: $2" || bad "$1 missing: $2"
}
if forge_has_area analog; then
    check_rel Virtuoso "$FORGE_CADENCE_ROOT/$FORGE_VIRTUOSO_RELEASE/tools/dfII/bin/virtuoso"
    check_rel Pegasus "$FORGE_CADENCE_ROOT/$FORGE_PEGASUS_RELEASE/bin/pegasus"
    check_rel Quantus "$FORGE_CADENCE_ROOT/$FORGE_QUANTUS_RELEASE/bin/qrc"
fi
check_rel Spectre "$FORGE_CADENCE_ROOT/$FORGE_SPECTRE_RELEASE/bin/spectre"
check_rel Xcelium "$FORGE_CADENCE_ROOT/$FORGE_XCELIUM_RELEASE/tools/bin/xrun"
if forge_has_area digital; then
    check_rel Genus "$FORGE_CADENCE_ROOT/$FORGE_DDI_RELEASE/bin/genus"
    check_rel Innovus "$FORGE_CADENCE_ROOT/$FORGE_DDI_RELEASE/bin/innovus"
    check_rel Conformal "$FORGE_CADENCE_ROOT/$FORGE_CONFORMAL_RELEASE/bin/lec"
fi
lic_host=${FORGE_CADENCE_LICENSE#*@} lic_port=${FORGE_CADENCE_LICENSE%@*}
if timeout 4 bash -c "exec 3<>/dev/tcp/$lic_host/$lic_port" 2>/dev/null; then ok "license server $FORGE_CADENCE_LICENSE answers"
else bad "license server $FORGE_CADENCE_LICENSE does not answer (off campus? VPN?)"; fi
[[ -r $FORGE_MOTIF_ROOT/usr/lib64/libXm.so.4 ]] && ok "Motif $FORGE_MOTIF_ROOT" || bad 'Motif missing; run: forge setup'
if forge_has_area analog; then
    if [[ -x /usr/bin/Xvfb || -x $FORGE_XVFB_ROOT/usr/bin/Xvfb ]]; then ok 'Xvfb (ADE)'
    else bad 'Xvfb missing: ADE cannot simulate; run: forge setup'; fi
    grep -qs 'VSEL_UseNextLicense' "$HOME/.cdsenv" ||
        warn 'no license VSEL_UseNextLicense in ~/.cdsenv; if Virtuoso pops up about Schematic Editor L, add: license VSEL_UseNextLicense string "always"'
fi
if python3 "$FORGE_HOME/libexec/pdk.py" status --pdk "$FORGE_PDK" --state "$FORGE_EDA_STATE" >/dev/null 2>&1; then
    ok "PDK $FORGE_PDK installed"
else
    bad "PDK $FORGE_PDK not installed; run: forge setup"
fi

if forge_has_area analog; then
    section "analog/"
    out=$(bash "$FORGE_HOME/libexec/check-analog-libs.sh" 2>&1) && ok "$out" || { bad 'analog/cds.lib and analog/libs disagree:'; sed 's/^/        /' <<< "$out"; }
    # A scratch library with the same name as a shared one hides it.
    if [[ -f ${FORGE_WORKSPACE:-/nonexistent}/cds.lib ]]; then
        while read -r lib; do
            [[ -n $lib ]] && warn "your workspace cds.lib also defines shared library $lib; rename or remove yours"
        done < <(comm -12 <(awk '$1 == "DEFINE" { print $2 }' "$FORGE_WORKSPACE/cds.lib" | sort -u) \
                          <(awk '$1 == "DEFINE" { print $2 }' "$forge_repo/analog/cds.lib" | sort -u))
    fi
fi
if forge_has_area digital; then
    section "digital/"
    out=$(bash "$FORGE_HOME/libexec/check-digital.sh" --no-compile 2>&1) && ok "$out" || { bad 'digital filelists:'; sed 's/^/        /' <<< "$out"; }
fi

section "Git"
if [[ -z $forge_repo ]]; then
    git config user.name >/dev/null && ok "commits as $(git config user.name)" || warn 'no Git name/email; run: forge github-ssh'
elif git -C "$forge_repo" rev-parse --git-dir >/dev/null 2>&1; then
    [[ -n $(git -C "$forge_repo" config user.name) ]] && ok "commits as $(git -C "$forge_repo" config user.name)" ||
        warn 'no Git name/email; run: forge github-ssh'
    url=$(git -C "$forge_repo" remote get-url origin 2>/dev/null || true)
    case $url in
      git@github.com:*) ok "origin $url";;
      https://*) warn "origin uses HTTPS ($url); to push without passwords: forge github-ssh";;
      '') warn 'no origin remote';;
      *) ok "origin $url";;
    esac
    ok "branch $(git -C "$forge_repo" rev-parse --abbrev-ref HEAD), $(git -C "$forge_repo" status --porcelain | wc -l) changed file(s)"
else
    warn "$forge_repo is not a Git checkout"
fi

if (( run )); then
    section "Tool runs (each starts once on a tiny input)"
    if [[ -z $FORGE_WORKSPACE || ! -d $FORGE_WORKSPACE ]]; then
        bad 'skipped: no workspace'
    else
        dir=$(forge_run_dir doctor)
        smoke=$FORGE_HOME/share/smoke
        # The tools need a display even without windows; use a private one.
        source "$FORGE_HOME/lib/xvfb.sh"
        if forge_xvfb_start; then
            trap forge_xvfb_stop EXIT
        elif [[ -n ${DISPLAY:-} ]]; then
            warn "no Xvfb found; tool runs use your display $DISPLAY"
        else
            warn 'no Xvfb and no DISPLAY; Virtuoso, Genus and Innovus runs will fail (run: forge setup)'
        fi
        # NAME REGEX TOOL ARGS...: run in its own folder, PASS if a log line
        # matches REGEX. Anchor markers: Genus echoes each line it sources.
        try() {
            local name=$1 marker=$2; shift 2
            mkdir -p "$dir/$name"
            (cd "$dir/$name" && timeout -k 10 300 bash "$FORGE_HOME/bin/forge-eda" "$@" </dev/null >tool.log 2>&1)
            local rc=$?
            if [[ $rc == 0 ]] && grep -Eq -- "$marker" "$dir/$name/tool.log"; then ok "$name"
            else bad "$name (exit $rc): $dir/$name/tool.log"; fi
        }
        try spectre 'completes with 0 errors' spectre "$smoke/rc.scs"
        try xrun '^FORGE_RTL_PASS' xrun -64bit -sv "$smoke/smoke.sv"
        if forge_has_area digital; then
            try genus '^FORGE_STARTUP_PASS' genus -no_gui -files "$smoke/startup.tcl"
            try innovus '^FORGE_STARTUP_PASS' innovus -no_gui -files "$smoke/startup.tcl"
        fi
        if forge_has_area analog; then
            # Headless Virtuoso in the workspace: every library resolves.
            mkdir -p "$dir/virtuoso"
            (cd "$FORGE_WORKSPACE" && timeout -k 10 300 bash "$FORGE_HOME/bin/forge-eda" virtuoso -nograph \
                -replay "$smoke/libcheck.il" -log "$dir/virtuoso/CDS.log" </dev/null >"$dir/virtuoso/tool.log" 2>&1)
            rc=$?
            # Only output lines (\o) count; \i lines echo the replayed file.
            log=$dir/virtuoso/CDS.log
            gone=$(grep -a -A1 '^\\w \*WARNING\* The directory: .* does not exist' "$log" 2>/dev/null |
                   grep -ao "for Lib '[^']*'" | sed "s/for Lib //; s/'//g" | sort -u | tr '\n' ' ')
            if grep -aq '^\\o FORGE_LIBCHECK_PASS' "$log" 2>/dev/null && [[ -z $gone ]]; then
                ok "virtuoso: $(grep -ao '^\\o FORGE_LIBCHECK_PASS.*' "$log" | head -1 | cut -c4-)"
            else
                bad "virtuoso (exit $rc): $log"
                [[ -z $gone ]] || echo "        libraries whose folder does not exist: $gone"
                grep -ao '^\\o FORGE_LIBCHECK_MISSING.*' "$log" 2>/dev/null | cut -c4- | sed 's/^/        /'
            fi
        fi
        echo "  Logs: $dir"
    fi
fi

printf '\n%s failure(s), %s warning(s).\n' "$fails" "$warns"
(( fails == 0 ))
