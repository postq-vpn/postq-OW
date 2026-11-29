# shellcheck shell=ash

DIAG_ROOT=/tmp/postq-diagnostics
DIAG_TTL=1800
DIAG_DEADLINE=180
DIAG_STEPS=6
DIAG_MEMBERS='summary.txt support-report.txt system.json core-info.json active-outbound.json config-masked.json dns-tests.json connectivity.json service-tests.json transport-tests.json pinguard.json rulesets.json routing.txt nftables.txt network-statistics.json http2-errors.json logs-masked.txt'

diagnostics_error() {
    printf '{"error":"%s"}\n' "$1"
}

diagnostics_session_allowed() {
    [ "${#1}" -eq 32 ] || return 1
    case "$1" in *[!0-9a-f]* | 00000000000000000000000000000000) return 1 ;; esac
    ubus -t 2 call session access "{\"ubus_rpc_session\":\"$1\",\"scope\":\"access-group\",\"object\":\"luci-app-postq\",\"function\":\"read\"}" |
        jq -e '.access == true' >/dev/null
}

diagnostics_init() {
    local mount_type attempt
    command -v flock >/dev/null || return 1
    mount_type="$(stat -f -c %T /tmp 2>/dev/null)"
    [ "$mount_type" = tmpfs ] || return 1
    [ ! -L "$DIAG_ROOT" ] || return 1
    mkdir -p "$DIAG_ROOT" || return 1
    [ "$(stat -c '%u:%a' "$DIAG_ROOT")" = 0:700 ] || return 1
    [ "$(stat -f -c %T "$DIAG_ROOT")" = tmpfs ] || return 1
    exec 9>"$DIAG_ROOT/control.lock"
    for attempt in 1 2; do
        flock -n 9 && return 0
        sleep 1
    done
    flock -n 9
}

diagnostics_now() {
    awk -F. '{print $1; exit}' /proc/uptime
}

diagnostics_status_write() {
    local state="$1" step="$2" result="$3" elapsed
    elapsed=$(( $(diagnostics_now) - DIAG_STARTED ))
    jq -cn --arg job_id "${DIAG_JOB##*/}" --arg state "$state" --arg result "$result" \
        --argjson step "$step" --argjson total "$DIAG_STEPS" --argjson elapsed "$elapsed" \
        '{job_id:$job_id,state:$state,step:$step,percent:($step*100/$total|floor),elapsed:$elapsed,result:$result}' \
        > "$DIAG_JOB/status.new" && mv "$DIAG_JOB/status.new" "$DIAG_JOB/status.json"
}

diagnostics_prune() {
    local dir expiry now
    now="$(diagnostics_now)"
    for dir in "$DIAG_ROOT"/job.*; do
        [ -d "$dir" ] && [ ! -L "$dir" ] || continue
        read -r expiry < "$dir/expires" || continue
        case "$expiry" in '' | *[!0-9]*) continue ;; esac
        if [ "$now" -ge "$expiry" ]; then
            (flock -n 7 && rm -rf "$dir") 7>"$dir/use.lock" || :
        fi
    done
}

diagnostics_find() {
    local dir owner expiry now
    now="$(diagnostics_now)"
    DIAG_JOB=
    for dir in "$DIAG_ROOT"/job.*; do
        [ -d "$dir" ] && [ ! -L "$dir" ] || continue
        [ -z "$2" ] || [ "${dir##*/}" = "$2" ] || continue
        read -r owner < "$dir/owner" || continue
        [ "$owner" = "$1" ] || continue
        read -r expiry < "$dir/expires" || continue
        case "$expiry" in '' | *[!0-9]*) continue ;; esac
        [ "$now" -lt "$expiry" ] || continue
        DIAG_JOB="$dir"
        return 0
    done
    return 1
}

diagnostics_pack() {
    local state="$1" members checks name digest skipped
    local started_utc="$2" size
    cd "$DIAG_JOB/report" || return 1
    checks=
    skipped=
    for name in $DIAG_MEMBERS; do
        [ -f "$name" ] && [ ! -L "$name" ] || return 1
        digest="$(sha256sum "$name")" || return 1
        checks="$checks${digest%% *} $name
"
        case "$name" in
            *.json)
                local reason
                reason="$(jq -r 'select(.status=="SKIP" or .status=="UNKNOWN") | .reason_code // .status' "$name")"
                [ -z "$reason" ] || skipped="$skipped$name $reason
"
                ;;
        esac
    done
    printf '%s' "$checks" | jq -Rn \
        --arg job "${DIAG_JOB##*/}" --arg state "$state" --arg start "$started_utc" \
        --arg end "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg version "$POSTQ_VERSION" --arg skipped "$skipped" \
        '{schema_version:1,job_id:$job,postq_version:$version,state:$state,started_utc:$start,ended_utc:$end,
          limits:{seconds:180,payload_bytes:20971520,report_bytes:2097152,parallelism:1},
          skipped:[$skipped|split("\n")[]|select(length>0)|split(" ")|{file:.[0],reason_code:.[1]}],
          sha256:[inputs|split(" ")|{(.[1]):.[0]}]|add}' > manifest.json || return 1
    size="$(du -sk . | awk '{print $1}')" || return 1
    [ "${size:-2049}" -le 2048 ] || return 1
    members="manifest.json $DIAG_MEMBERS"
    # Intentional field splitting of the fixed filenames.
    # shellcheck disable=SC2086
    timeout -s KILL 8 tar -czf "$DIAG_JOB/archive.new" $members &&
        mv "$DIAG_JOB/archive.new" "$DIAG_JOB/archive.tar.gz"
}

diagnostics_worker() {
    local state=completed step=0 name phase started_utc result=insufficient_data
    local DIAG_CONFIG DIAG_LEAF= DIAG_SNAPSHOT_START= DIAG_SNAPSHOT_END=
    exec 9>&-
    started_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    trap 'rm -f "$DIAG_JOB/archive.new"' EXIT
    trap 'exit 1' INT TERM HUP
    cd "$DIAG_JOB/report" || return 1
    for name in $DIAG_MEMBERS; do
        case "$name" in
            *.json) printf '{"status":"SKIP","reason_code":"NOT_RUN"}\n' > "$name" ;;
            *) printf 'SKIP NOT_RUN\n' > "$name" ;;
        esac
    done
    DIAG_CONFIG="$(config_get_value_or_default config_path "$SING_BOX_CONFIG_PATH_DEFAULT")"
    for phase in system outbound dns services network logs; do
        if [ -e "$DIAG_JOB/cancel" ]; then
            state=cancelled
            break
        fi
        if [ "$(( $(diagnostics_now) - DIAG_STARTED ))" -ge "$((DIAG_DEADLINE - 15))" ]; then
            state=partial
            break
        fi
        "diagnostics_collect_$phase"
        step=$((step + 1))
        diagnostics_status_write running "$step" pending
    done
    if [ -e "$DIAG_JOB/cancel" ]; then
        state=cancelled
    elif [ "$(( $(diagnostics_now) - DIAG_STARTED ))" -ge "$((DIAG_DEADLINE - 15))" ]; then
        state=partial
    fi
    if [ -n "$DIAG_SNAPSHOT_START" ] && [ -n "$DIAG_SNAPSHOT_END" ]; then
        if [ "$DIAG_SNAPSHOT_START" != "$DIAG_SNAPSHOT_END" ]; then
            result=selector_changed
        else
            result=limited
        fi
    fi
    diagnostics_summary "$state" "$result"
    printf '%s\n' "$(( $(diagnostics_now) + DIAG_TTL ))" > "$DIAG_JOB/expires.new"
    mv "$DIAG_JOB/expires.new" "$DIAG_JOB/expires"
    if (diagnostics_pack "$state" "$started_utc"); then
        diagnostics_status_write "$state" "$step" "$result"
    else
        diagnostics_status_write failed "$step" archive_failed
    fi
    rm -rf "$DIAG_JOB/report"
}

# One janitor per router, independent of the worker. It can reap an
# interrupted job and leaves a streaming download alone until it releases
# use.lock. Expiration is also checked on every request.
diagnostics_janitor() {
    exec 8>&- 9>&-
    exec 6>"$DIAG_ROOT/janitor.lock"
    flock -n 6 || return
    while :; do
        if diagnostics_init; then
            diagnostics_prune
            set -- "$DIAG_ROOT"/job.*
            if [ ! -d "$1" ]; then
                # Release the janitor lock before the control lock so a new
                # start can always schedule a replacement.
                exec 6>&-
                return
            fi
        fi
        exec 9>&-
        sleep 30
    done
}

diagnostics_start() {
    local count=0 dir DIAG_STARTED
    local utility
    for utility in timeout sha256sum tar gzip; do
        command -v "$utility" >/dev/null || { diagnostics_error unavailable; return; }
    done
    exec 8>"$DIAG_ROOT/active.lock"
    flock -n 8 || { diagnostics_error busy; return; }
    for dir in "$DIAG_ROOT"/job.*; do
        [ ! -d "$dir" ] || count=$((count + 1))
    done
    if diagnostics_find "$1" ''; then
        (flock -n 7 && rm -rf "$DIAG_JOB") 7>"$DIAG_JOB/use.lock" ||
            { diagnostics_error busy; return; }
        count=$((count - 1))
    fi
    [ "$count" -lt 8 ] || { diagnostics_error busy; return; }
    if ! df -Pk "$DIAG_ROOT" | awk 'NR==2 && $4 >= 4096 {ok=1} END {exit !ok}' ||
        ! awk '/^MemAvailable:/ && $2 >= 4096 {ok=1} END {exit !ok}' /proc/meminfo; then
        diagnostics_error low_resources
        return
    fi
    DIAG_JOB="$(mktemp -d "$DIAG_ROOT/job.XXXXXXXXXX")" || { diagnostics_error unavailable; return; }
    DIAG_STARTED="$(diagnostics_now)"
    if ! mkdir "$DIAG_JOB/report" || ! printf '%s\n' "$DIAG_STARTED" > "$DIAG_JOB/started" || ! printf '%s\n' "$1" > "$DIAG_JOB/owner" ||
        ! printf '%s\n' "$((DIAG_STARTED + DIAG_DEADLINE + DIAG_TTL))" > "$DIAG_JOB/expires" ||
        ! diagnostics_status_write running 0 pending; then
        rm -rf "$DIAG_JOB"
        diagnostics_error unavailable
        return
    fi
    (diagnostics_worker) </dev/null >/dev/null 2>&1 &
    (diagnostics_janitor) </dev/null >/dev/null 2>&1 &
    cat "$DIAG_JOB/status.json"
}

diagnostics_http_error() {
    printf 'Status: %s\r\nCache-Control: no-store\r\nContent-Length: 0\r\n\r\n' "$1"
}

diagnostics_download() {
    local archive size stamp
    exec 7>"$DIAG_JOB/use.lock"
    flock -n 7 || { diagnostics_http_error '409 Conflict'; return; }
    archive="$DIAG_JOB/archive.tar.gz"
    if [ ! -f "$archive" ] || [ -L "$archive" ]; then
        diagnostics_http_error '404 Not Found'
        return
    fi
    size="$(wc -c < "$archive" | tr -d '[:space:]')"
    stamp="$(date -u +%Y%m%d-%H%M%S)"
    exec 9>&-
    printf 'Content-Type: application/gzip\r\nContent-Disposition: attachment; filename="postq-diagnostics-%s.tar.gz"\r\nContent-Length: %s\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n' "$stamp" "$size"
    # CGI can observe delivery into the web server's pipe, not into the browser.
    # Keep the result retryable until TTL or explicit deletion.
    cat "$archive"
}

diagnostics_dispatch() (
    local action="$1" session="${2:-}" job="${3:-}" DIAG_JOB
    umask 077
    if ! diagnostics_session_allowed "$session" 2>/dev/null; then
        if [ "$action" = diagnostics_download ]; then diagnostics_http_error '403 Forbidden'; else diagnostics_error forbidden; fi
        return
    fi
    if ! diagnostics_init 2>/dev/null; then
        if [ "$action" = diagnostics_download ]; then diagnostics_http_error '503 Service Unavailable'; else diagnostics_error unavailable; fi
        return
    fi
    session="$(printf '%s' "$session" | sha256sum)" || return 1
    session="${session%% *}"
    diagnostics_prune
    if [ "$action" = diagnostics_start ]; then
        diagnostics_start "$session"
        return
    fi
    if [ "$action" != diagnostics_status ] || [ -n "$job" ]; then
        case "$job" in
            job.*) case "${job#job.}" in '' | *[!a-zA-Z0-9]*) return 1 ;; esac ;;
            *) return 1 ;;
        esac
        [ "${#job}" -eq 14 ] || return 1
    fi
    if ! diagnostics_find "$session" "$job"; then
        if [ "$action" = diagnostics_download ]; then diagnostics_http_error '404 Not Found'; else diagnostics_error not_found; fi
        return
    fi
    case "$action" in
        diagnostics_download) diagnostics_download ;;
        diagnostics_status)
            if jq -e '.state == "running"' "$DIAG_JOB/status.json" >/dev/null &&
                (flock -n 8) 8>"$DIAG_ROOT/active.lock"; then
                jq -c '. + {state:"failed",result:"worker_stopped"}' "$DIAG_JOB/status.json"
            elif jq -e '.state == "running"' "$DIAG_JOB/status.json" >/dev/null; then
                local started
                read -r started < "$DIAG_JOB/started"
                jq -c --argjson elapsed "$(( $(diagnostics_now) - started ))"                     'if .state=="running" then .elapsed=$elapsed else . end' "$DIAG_JOB/status.json"
            elif [ -f "$DIAG_JOB/summary.json" ]; then
                jq -cs '.[0] + {checks:.[1]}' "$DIAG_JOB/status.json" "$DIAG_JOB/summary.json"
            else
                cat "$DIAG_JOB/status.json"
            fi
            ;;
        diagnostics_cancel) touch "$DIAG_JOB/cancel" && printf '{}\n' ;;
        diagnostics_delete)
            if jq -e '.state == "running"' "$DIAG_JOB/status.json" >/dev/null &&
                ! (flock -n 8) 8>"$DIAG_ROOT/active.lock"; then
                diagnostics_error busy
            elif (flock -n 7 && rm -rf "$DIAG_JOB") 7>"$DIAG_JOB/use.lock"; then
                printf '{}\n'
            else
                diagnostics_error busy
            fi
            ;;
    esac
)
