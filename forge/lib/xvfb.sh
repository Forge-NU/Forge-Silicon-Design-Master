# shellcheck shell=bash
# A private X display for headless tool runs (doctor --run, tests), so they
# never open windows on, or depend on, the user's own desktop. Even
# "virtuoso -nograph" needs a display. Source this file, then:
#   forge_xvfb_start || ...   sets DISPLAY (and FORGE_XVFB_PID if it started one)
#   forge_xvfb_stop           stops only the Xvfb it started
# FORGE_TEST_DISPLAY, when set, is used as is and nothing is started.

forge_xvfb_start() {
    if [[ -n ${FORGE_TEST_DISPLAY:-} ]]; then
        export DISPLAY=$FORGE_TEST_DISPLAY
        return 0
    fi
    local bin='' candidate file n _
    for candidate in /usr/bin/Xvfb "${FORGE_XVFB_ROOT:-/nonexistent}/usr/bin/Xvfb"; do
        if [[ -x $candidate ]]; then bin=$candidate; break; fi
    done
    [[ -n $bin ]] || return 1
    file=$(mktemp "${TMPDIR:-/tmp}/forge-xvfb.XXXXXX") || return 1
    # -displayfd: Xvfb picks a free display and writes its number when ready.
    "$bin" -displayfd 3 -screen 0 1400x1000x24 -nolisten tcp 3>"$file" >/dev/null 2>&1 </dev/null &
    FORGE_XVFB_PID=$!
    for _ in $(seq 100); do
        [[ -s $file ]] && break
        kill -0 "$FORGE_XVFB_PID" 2>/dev/null || break
        sleep 0.1
    done
    n=$(head -n 1 "$file" 2>/dev/null)
    rm -f -- "$file"
    if [[ ! $n =~ ^[0-9]+$ ]]; then
        forge_xvfb_stop
        return 1
    fi
    export DISPLAY=:$n
}

forge_xvfb_stop() {
    if [[ -n ${FORGE_XVFB_PID:-} ]]; then
        kill "$FORGE_XVFB_PID" 2>/dev/null
        wait "$FORGE_XVFB_PID" 2>/dev/null
    fi
    FORGE_XVFB_PID=''
    return 0
}
