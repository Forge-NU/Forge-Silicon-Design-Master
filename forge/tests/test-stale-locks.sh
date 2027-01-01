#!/usr/bin/env bash
# forge clear-locks (forge/libexec/clear-stale-locks.sh): your dead,
# reused-PID and other-host Cadence locks are removed; live locks and other
# users' locks are kept. Ported from Silicon-Design-FL26 tests/stale-locks.sh.
source "$(dirname -- "$0")/lib.sh"
proj=$T/proj lib=$T/mylib
mkdir -p "$proj/Lib/cell/schematic" "$lib/cell/layout"
printf 'DEFINE Lib %s/Lib\nDEFINE mylib "%s"\n' "$proj" "$lib" > "$proj/cds.lib"
host=$(hostname -s)
stake() {  # FILE USER HOST PID CREATED
    printf 'LockStakeVersion 1.1\nLoginName %s\nHostName %s\nProcessIdentifier %s\nProcessCreationTime_UTC %s\n' \
        "$2" "$3" "$4" "$5" > "$1.cdslck"
    : > "$1.cdslck.RHEL30.$3.$4"
}
sleep 300 & live=$!; disown "$live"
trap 'kill $live 2>/dev/null; _t_cleanup' EXIT
live_start=$(( $(date +%s) - $(ps -o etimes= -p $live | tr -d ' ') ))
s=$proj/Lib/cell/schematic
stake "$s/dead.oa" "$USER" "$host" 999999 1
stake "$s/live.oa" "$USER" "$host" "$live" "$live_start"
# OpenAccess can record its creation time long after a slow Virtuoso start.
stake "$s/slow.oa" "$USER" "$host" "$live" "$((live_start + 60))"
stake "$s/reused.oa" "$USER" "$host" "$live" 1
stake "$lib/cell/layout/remote.oa" "$USER" other-vlab-host.coe.neu.edu 1234 1
stake "$s/other.oa" someone-else "$host" 999999 1
cd "$proj"
t_ok 'clear-locks with FORGE_KEEP_REMOTE_LOCKS=1' env FORGE_KEEP_REMOTE_LOCKS=1 bash "$FORGE_BIN" clear-locks
t_ok 'remote lock kept with FORGE_KEEP_REMOTE_LOCKS=1' test -e "$lib/cell/layout/remote.oa.cdslck"
t_ok 'clear-locks' forge clear-locks
t_has 'it reports what it removed' "$(cat "$T/last.out")" 'removed stale lock'
for gone in "$s/dead.oa.cdslck" "$s/dead.oa.cdslck.RHEL30.$host.999999" "$s/reused.oa.cdslck" \
            "$lib/cell/layout/remote.oa.cdslck" "$lib/cell/layout/remote.oa.cdslck.RHEL30.other-vlab-host.coe.neu.edu.1234"; do
    t_ok "stale removed: ${gone#"$T/"}" test ! -e "$gone"
done
for kept in "$s/live.oa.cdslck" "$s/slow.oa.cdslck" "$s/other.oa.cdslck"; do
    t_ok "kept: ${kept#"$T/"}" test -e "$kept"
done
t_done
