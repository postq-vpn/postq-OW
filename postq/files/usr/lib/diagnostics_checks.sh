# shellcheck shell=ash

diagnostics_skip() {
    printf '{"status":"SKIP","reason_code":"%s"}\n' "$2" > "$1"
}

diagnostics_guard() {
    [ ! -e "$DIAG_JOB/cancel" ] &&
        [ "$(( $(diagnostics_now) - DIAG_STARTED ))" -lt "$((DIAG_DEADLINE - 15))" ]
}

# Bound both wall time and input size before parsing. A clipped document is
# rejected by jq. The caller only writes the resulting allowlisted projection.
diagnostics_limited() {
    diagnostics_guard || return 1
    timeout -s KILL 4 "$@" 2>/dev/null | head -c 1048576
}

diagnostics_log_counts() {
    awk '
        /INTERNAL_ERROR received from peer/ {internal++}
        /DATA after END_STREAM/ {end_stream++}
        /(^|[^[:alnum:]])EOF([^[:alnum:]]|$)/ {eof++}
        /timeout|timed out/ {timeout++}
        /TLS|tls:/ {tls++}
        /DNS|dns:/ {dns++}
        /Pin [Gg]uard/ {pin++}
        /[Uu][Rr][Ll][Tt]est/ {urltest++}
        END {printf "{\"internal_error\":%d,\"data_after_end_stream\":%d,\"eof\":%d,\"timeout\":%d,\"tls\":%d,\"dns\":%d,\"pin_guard\":%d,\"urltest\":%d}\n",
            internal,end_stream,eof,timeout,tls,dns,pin,urltest}
    '
}

diagnostics_system_log_counts() {
    local snapshot
    snapshot="$(diagnostics_limited logread | tail -n 500)"
    if [ -n "$snapshot" ]; then
        printf '%s\n' "$snapshot" | grep -Ei 'postq|sing-box' | diagnostics_log_counts
    else
        printf 'null\n'
    fi
}

diagnostics_hash() {
    [ -f "$1" ] || return 0
    timeout -s KILL 4 sha256sum "$1" | awk 'length($1)==64 && $1 !~ /[^a-f0-9]/ {print $1}'
}

diagnostics_collect_system() {
    local release kernel arch core check config_size pid dns_type cache_count newest_cache free_kib wrapper_hash executable_hash
    release="$(sed -n "s/^DISTRIB_RELEASE='\([0-9][0-9.]*\)'$/\1/p" /etc/openwrt_release | head -n 1)"
    kernel="$(uname -r | cut -d- -f1)"
    arch="$(uname -m)"
    core="$(diagnostics_limited sing-box version | awk 'NR==1 && $1=="sing-box" && $2=="version" && $3 ~ /^[0-9]+[.][0-9]+[.][0-9]+([-a-zA-Z0-9.]+)?$/ {print substr($3,1,80)}')"
    pid="$(pidof sing-box | awk '{print $1+0}')"
    wrapper_hash="$(diagnostics_hash /usr/bin/sing-box)"
    if [ -n "$pid" ]; then executable_hash="$(diagnostics_hash "/proc/$pid/exe")"; fi
    free_kib="$(df -Pk "$DIAG_ROOT" | awk 'NR==2 {print $4+0}')"
    jq -cn --argjson free "${free_kib:-null}" --arg release "$release" --arg kernel "$kernel" --arg arch "$arch" \
        --argjson uptime "$(diagnostics_now)" --argjson mem "$(awk '/MemAvailable:/ {print $2+0; exit}' /proc/meminfo)" \
        '{status:"PASS",openwrt:$release,kernel:$kernel,architecture:$arch,uptime_s:$uptime,memory_available_kib:$mem,tmp_available_kib:$free}' > system.json
    check=SKIP
    config_size="$(stat -c %s "$DIAG_CONFIG" 2>/dev/null)"
    if [ -f "$DIAG_CONFIG" ] && [ "${config_size:-0}" -le 1048576 ]; then
        # A core can open its configured log file when constructing the box.
        # Validate over stdin with file logging and cache construction disabled.
        if jq -ce 'objects | del(.log.output) | .experimental.cache_file.enabled=false' "$DIAG_CONFIG" |
            timeout -s KILL 4 sing-box check -c /dev/stdin >/dev/null 2>&1; then
            check=PASS
        else
            check=WARN
        fi
    fi
    jq -cn --arg version "$core" --arg check "$check" --arg wrapper "$wrapper_hash" --arg exe "${executable_hash:-}" --argjson pid "${pid:-null}" \
        '{status:(if $version=="" then "UNKNOWN" else "PASS" end),version:$version,pid:$pid,config_check:$check,config_check_scope:"WITHOUT_FILE_LOG_AND_CACHE",sha256:{wrapper:$wrapper,running_executable:$exe}}' > core-info.json
    config_get dns_type settings dns_type
    case "$dns_type" in udp|tcp|doh|dot|https|tls|quic|h3) ;; *) dns_type=unknown ;; esac
    local ipv6 quic global kill_switch
    config_get_bool ipv6 settings enable_ipv6 0
    config_get quic settings disable_quic
    case "$quic" in 0|1|all) ;; *) quic=unknown ;; esac
    global=0
    [ -z "$(get_global_proxy_section)" ] || global=1
    config_get_bool kill_switch settings block_leaks 0
    set -- "$SUBSCRIPTION_CACHE_FOLDER"/*.json
    cache_count=0
    newest_cache=0
    local cache modified
    for cache in "$@"; do
        [ -f "$cache" ] || continue
        cache_count=$((cache_count + 1))
        modified="$(stat -c %Y "$cache")"
        if [ "${modified:-0}" -gt "$newest_cache" ]; then newest_cache="$modified"; fi
        [ "$cache_count" -lt 128 ] || break
    done
    jq -cn --argjson cached "$cache_count" --argjson newest "$newest_cache" --arg dns "$dns_type" --arg quic "$quic" --argjson ipv6 "$ipv6" \
        --argjson global "$global" --argjson kill "$kill_switch" \
        '{status:"PASS",dns_type:$dns,ipv6:($ipv6==1),quic:$quic,global_proxy:($global==1),kill_switch:($kill==1),subscription_cache:{files:$cached,capped:($cached==128),newest_mtime_epoch:(if $newest==0 then null else $newest end),origin_status:"UNKNOWN"}}' > config-masked.json
    diagnostics_system_log_counts > "$DIAG_JOB/log-start.json"
}

diagnostics_resolve_selector() {
    jq -ce --arg root "$1" '
        def resolve($tag; $seen; $auto):
            if ($seen|length)>=12 or ($seen|index($tag))!=null then empty
            else .proxies[$tag] as $p |
                if ($p|type)!="object" then empty
                elif ($p.now|type)=="string" and $p.now!="" then
                    resolve($p.now; $seen+[$tag]; $auto or (($p.type//""|ascii_downcase)=="urltest"))
                elif ["selector","urltest","fallback","loadbalance"]|index(($p.type//""|ascii_downcase)) then empty
                else {tag:$tag, mode:(if $auto then "auto" else "manual" end),type:($p.type//""|ascii_downcase)}
                end
            end;
        resolve($root; []; false)'
}

diagnostics_snapshot() {
    command -v curl >/dev/null || return 1
    local section
    section="$(get_global_proxy_section)"
    priority_clash_setup
    curl --disable --noproxy '*' --max-time 3 --max-filesize 524288 --fail --silent \
        --header "$PRIORITY_CLASH_AUTH" "$PRIORITY_CLASH_URL/proxies" |
        head -c 524288 | diagnostics_resolve_selector "$(get_outbound_tag_by_section "${section:-main}")"
}

diagnostics_config_projection() {
    jq -ce --arg tag "$1" '
        def enum($allowed): . as $v | if $allowed|index($v) then $v else null end;
        def small: if type=="number" and .>=0 and .<=16777216 then . else null end;
        def boolean: if type=="boolean" then . else null end;
        [.outbounds[]? | select(.tag==$tag)][0] // empty |
        {
            status:"PASS",
            protocol:(.type|enum(["vless","vmess","shadowsocks","trojan","hysteria","hysteria2","tuic","socks","http","direct","wireguard"])),
            transport:(if .tls.reality.enabled==true then "reality" else
                ((.transport.type // "tcp")|enum(["tcp","xhttp","ws","grpc","http","httpupgrade","quic"])) end),
            flow:(.flow|enum(["xtls-rprx-vision"])),
            alpn:([.tls.alpn[]? | enum(["h2","h3","http/1.1"]) | select(.!=null)]|unique),
            xhttp:(if .transport.type=="xhttp" then .transport | {
                mode:(.mode|enum(["auto","packet-up","stream-up","stream-one"])),
                uplink_method:((.uplink_http_method//.uplink_method)|enum(["GET","POST","PUT"])),
                uplink_data_placement:(.uplink_data_placement|enum(["auto","body","header","cookie"])),
                session_placement:(.session_placement|enum(["path","query","header","cookie"])),
                chunk_size:(.uplink_chunk_size|small),
                no_sse_header:(.no_sse_header|boolean),
                xmux_configured:(.xmux!=null)
            } else null end)
        }'
}

diagnostics_server_tls() {
    local started start_ms code target server port sni status reason
    command -v openssl >/dev/null || { diagnostics_skip connectivity.json OPENSSL_UNAVAILABLE; return; }
    diagnostics_guard || return
    target="$(head -c 1048576 "$DIAG_CONFIG" | jq -ce --arg tag "$DIAG_LEAF" '
        .outbounds[]? | select(.tag==$tag and .transport.type=="xhttp" and
            .tls.enabled==true and .tls.reality.enabled!=true) |
        {server:.server,port:.server_port,sni:(.tls.server_name//.server)}')"
    if [ -z "$target" ]; then
        diagnostics_skip connectivity.json NO_VERIFIABLE_XHTTP_TLS_ENDPOINT
        return
    fi
    server="$(printf '%s' "$target" | jq -r '.server | strings')"
    port="$(printf '%s' "$target" | jq -r '.port | numbers | select(.>=1 and .<=65535 and floor==.)')"
    sni="$(printf '%s' "$target" | jq -r '.sni | strings')"
    # Only the generated outbound's destination can be dialed. None of these
    # strings are copied into checks, and s_client receives no application data.
    case "$server" in '' | -* | *[!a-zA-Z0-9.:-]*) return ;; esac
    case "$sni" in '' | -* | *[!a-zA-Z0-9.-]*) return ;; esac
    [ -n "$port" ] || return
    case "$server" in *:*) server="[$server]" ;; esac
    started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    start_ms="$(diagnostics_now_ms)"
    timeout -s KILL 5 openssl s_client -connect "$server:$port" -servername "$sni"         -verify_hostname "$sni" -verify_return_error </dev/null >/dev/null 2>&1
    code=$?
    if [ "$code" -eq 0 ]; then status=PASS; reason=TLS_HANDSHAKE_OK; else status=WARN; reason=TLS_HANDSHAKE_UNVERIFIED; fi
    diagnostics_measure "$started" "$start_ms" not_verified xhttp_server_tls "$status" "$reason" "$code" |
        jq -c '. + {transport:"xhttp",outbound_id:"host-1",limitations:["TLS_ONLY","OS_TRUST_STORE","NO_VLESS_OR_LAN_PATH_PROOF"]} |
          {status:"SKIP",reason_code:"NO_READ_ONLY_ACTIVE_OUTBOUND_PROBE",tests:[.]}' > connectivity.json
}

diagnostics_collect_outbound() {
    local mode config
    DIAG_SNAPSHOT_START="$(diagnostics_snapshot)"
    DIAG_LEAF="$(printf '%s' "$DIAG_SNAPSHOT_START" | jq -r '.tag // empty')"
    if [ -n "$DIAG_LEAF" ]; then
        mode="$(printf '%s' "$DIAG_SNAPSHOT_START" | jq -r .mode)"
        if [ -f "$DIAG_CONFIG" ]; then
            config="$(head -c 1048576 "$DIAG_CONFIG" | diagnostics_config_projection "$DIAG_LEAF")"
        fi
        printf '%s' "${config:-null}" | jq -c --arg mode "$mode" \
            '{status:"PASS",selector_scope:"primary_section",outbound_id:"host-1",mode:$mode,config:.}' > active-outbound.json
    else
        printf '{"status":"UNKNOWN","reason_code":"ACTIVE_LEAF_UNAVAILABLE"}\n' > active-outbound.json
    fi
    # /proxies/:tag/delay updates URLTest history and can trigger reselection.
    # Even a bounded HEAD via that API would affect the control measurement.
    diagnostics_skip connectivity.json NO_READ_ONLY_ACTIVE_OUTBOUND_PROBE
    if [ -n "$DIAG_LEAF" ] && [ -f "$DIAG_CONFIG" ]; then diagnostics_server_tls; fi
    diagnostics_skip transport-tests.json ENDPOINT_UNAVAILABLE
}

diagnostics_now_ms() {
    awk '{printf "%.0f\n", $1*1000; exit}' /proc/uptime
}

diagnostics_measure() {
    local started="$1" start_ms="$2" scope="$3" test="$4" status="$5" reason="$6" code="$7" http="${8:-null}" bytes="${9:-0}"
    jq -cn --arg id "$test" --arg started "$started" --arg scope "$scope" \
        --arg status "$status" --arg reason "$reason" --argjson code "$code" --argjson http "$http" --argjson bytes "$bytes" \
        --argjson ms "$(( $(diagnostics_now_ms) - start_ms ))" \
        '{test_id:$id,started_utc:$started,duration_ms:$ms,timing_resolution_ms:10,status:$status,reason_code:$reason,
          test_scope:$scope,transport:null,outbound_id:null,bytes:$bytes,http_status:$http,exit_code:$code,masked_error:null,
          limitations:(if $scope=="router_dns" then ["NO_LAN_PATH_PROOF"] else ["HEAD_ONLY","NO_LAN_PATH_PROOF"] end)}'
}

diagnostics_dns_probes() {
    local domain family resolver address port log started start_ms code reason status prefix bytes
    prefix="${SB_FAKEIP_INET4_RANGE%.*.*.*}"
    for resolver in system dnsmasq sing_box; do
        case "$resolver" in
            system) address=; port=53 ;;
            dnsmasq) address=127.0.0.1; port=53 ;;
            sing_box) address="$SB_DNS_INBOUND_ADDRESS"; port="$SB_DNS_INBOUND_PORT" ;;
        esac
        for domain in youtube.com www.youtube.com telegram.org instagram.com www.instagram.com gstatic.com; do
            for family in A AAAA; do
                diagnostics_guard || return 0
                started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
                start_ms="$(diagnostics_now_ms)"
                set -- +time=1 +tries=1 +bufsize=1232 +ignore +noall +comments +answer +stats -p "$port" "$domain" "$family"
                [ -z "$address" ] || set -- "@$address" "$@"
                log="$(timeout -s KILL 2 dig "$@" 2>/dev/null)"
                code=$?
                status=WARN
                case "$log" in
                    *'status: NXDOMAIN,'*) reason=NXDOMAIN ;;
                    *'status: REFUSED,'*) reason=REFUSED ;;
                    *'status: SERVFAIL,'*) reason=SERVFAIL ;;
                    *'status: NOERROR,'*)
                        if printf '%s\n' "$log" | awk -v family="$family" '$4==family {found=1} END {exit !found}'; then
                            status=PASS
                            if printf '%s\n' "$log" | awk -v p="$prefix" '$4=="A" && (index($5,p".18.")==1 || index($5,p".19.")==1) {found=1} END {exit !found}'; then reason=FAKEIP; else reason=ANSWER; fi
                        else reason=NO_ANSWER
                        fi ;;
                    *'timed out'* | *'no servers could be reached'*) reason=DNS_TIMEOUT ;;
                    *) reason=DNS_ERROR ;;
                esac
                bytes="$(printf '%s\n' "$log" | awk '$2=="MSG" && $3=="SIZE" && $5~/^[0-9]+$/ {print $5+0; exit}')"
                diagnostics_measure "$started" "$start_ms" router_dns "$resolver/$domain/$family" "$status" "$reason" "$code" null "${bytes:-null}"
            done
        done
    done
}

diagnostics_collect_dns() {
    if command -v dig >/dev/null; then
        diagnostics_dns_probes | jq -cs '{status:(if length==0 then "SKIP" elif any(.[];.status=="WARN") then "WARN" else "PASS" end),
            tests:.,bootstrap:{status:"SKIP",reason_code:"NO_SEPARATE_PROBE"},doh_dot:{status:"SKIP",reason_code:"NO_SEPARATE_PROBE"}}' > dns-tests.json
    else
        diagnostics_skip dns-tests.json DIG_UNAVAILABLE
    fi
}

diagnostics_service_probes() {
    local domain started start_ms http code status reason
    for domain in www.youtube.com telegram.org www.instagram.com; do
        diagnostics_guard || return 0
        started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        start_ms="$(diagnostics_now_ms)"
        http="$(curl --disable --noproxy '*' --head --silent --output /dev/null --write-out '%{http_code}' \
            --connect-timeout 3 --max-time 5 --proto '=https' "https://$domain/")"
        code=$?
        status=WARN
        case "$http" in
            [1-5][0-9][0-9]) status=PASS; reason=HTTP_REACHED ;;
            *) http=null
                case "$code" in
                    6) reason=DNS_ERROR ;;
                    7) reason=TCP_ERROR ;;
                    28) reason=TIMEOUT ;;
                    35|51|60) reason=TLS_ERROR ;;
                    *) reason=HTTP_UNAVAILABLE ;;
                esac ;;
        esac
        diagnostics_measure "$started" "$start_ms" not_verified "$domain" "$status" "$reason" "$code" "$http"
    done
}

diagnostics_collect_services() {
    if command -v curl >/dev/null; then
        diagnostics_service_probes | jq -cs '{status:(if length==0 then "SKIP" elif any(.[];.status=="WARN") then "WARN" else "PASS" end),
          tests:.,limitations:["ROUTER_HEAD_ONLY","VPN_AND_SERVICE_FUNCTION_UNVERIFIED"]}' > service-tests.json
    else
        diagnostics_skip service-tests.json CURL_UNAVAILABLE
    fi
}

diagnostics_listener() {
    local port="$1" proto="$2"
    awk -v port="$(printf '%04X' "$port")" -v proto="$proto" '
        $2 ~ (":"port"$") && (proto=="udp" || $4=="0A") {present=1}
        END {print present?"true":"false"}' "/proc/net/$proto" "/proc/net/${proto}6" 2>/dev/null
}

diagnostics_interface() {
    local device mtu
    network_get_device device "$1"
    case "$device" in '' | . | .. | *[!a-zA-Z0-9_.:-]*) printf 'null\n'; return ;; esac
    read -r mtu < "/sys/class/net/$device/mtu" || mtu=null
    case "$mtu" in '' | *[!0-9]*) mtu=null ;; esac
    jq -cn --argjson mtu "$mtu" '{mtu:$mtu}'
}

diagnostics_proc_number() {
    local value
    read -r value < "$1" 2>/dev/null || value=
    case "$value" in '' | *[!0-9]*) value=null ;; esac
    printf '%s\n' "$value"
}

diagnostics_collect_network() {
    local family counts
    for family in 4 6; do
        printf 'IPv%s PostQ policy rules\n' "$family"
        diagnostics_limited ip "-$family" rule list 2>/dev/null |
            awk -v table="$RT_TABLE_ID" -v priority="$RT_RULE_PRIORITY" -v name="$RT_TABLE_NAME" '
                $1==priority":" || ($0~("lookup "table"$") || (name!="" && $0~("lookup "name"$"))) {
                    mark=""; for(i=1;i<NF;i++) if ($i=="fwmark" && $(i+1)~/^0x[[:xdigit:]x\/]+$/) mark=$(i+1)
                    print "policy-rule fwmark="mark" lookup="table
                }'
    done | awk 'BEGIN {print "Filtered policy rules"} {print}' > routing.txt
    for family in 4 6; do
        printf 'IPv%s route types in table %s\n' "$family" "$RT_TABLE_ID"
        diagnostics_limited ip "-$family" route list table "$RT_TABLE_ID" |
            awk '$1=="local" || $1=="blackhole" || $1=="unreachable" || $1=="prohibit" {print $1; next} NF {print "unicast"}' |
            sort | uniq -c
    done >> routing.txt
    if counts="$(diagnostics_limited nft -j list table inet "$NFT_TABLE_NAME" |
        jq -ce '
            def enum($list): . as $v | if $list|index($v) then $v else null end;
            def number: if type=="number" and .>=0 then . else null end;
            def chain_id($chains; $name): ($chains|index($name)) as $index |
                if $index==null then null else ("chain-"+(($index+1)|tostring)) end;
            .nftables | ([.[]|.chain.name // empty][0:64]) as $chains | {
                status:"PASS",
                chains:([.[] | .chain // empty | {
                    id:chain_id($chains;.name),
                    hook:(.hook|enum(["prerouting","input","forward","output","postrouting","ingress"])),
                    priority:(.prio|if type=="number" then . else null end),
                    type:(.type|enum(["filter","route","nat"])),
                    policy:(.policy|enum(["accept","drop"]))
                }][0:64]),
                rules:([.[] | .rule // empty | {
                    chain:chain_id($chains;.chain),
                    targets:[.expr[]? | (.jump.target // .goto.target // empty) | chain_id($chains;.)],
                    expressions:([.expr[]? | keys[] |
                        enum(["match","lookup","counter","mangle","tproxy","accept","drop","reject","return","jump","goto","redirect"]) |
                        select(.!=null)]|unique),
                    counters:[.expr[]? | .counter | objects | {packets:(.packets|number),bytes:(.bytes|number)}],
                    tproxy_ports:[.expr[]? | .tproxy | objects | .port | numbers]
                }][0:256])
            }')"; then
        printf '%s\n' "$counts" > nftables.txt
    else
        printf 'UNKNOWN POSTQ_TABLE_UNAVAILABLE\n' > nftables.txt
    fi
    local tproxy_listening dns_listening clash_listening retransmits
    tproxy_listening="$(diagnostics_listener "$SB_TPROXY_INBOUND_PORT" tcp)"
    dns_listening="$(diagnostics_listener "$SB_DNS_INBOUND_PORT" udp)"
    clash_listening="$(diagnostics_listener "$SB_CLASH_API_CONTROLLER_PORT" tcp)"
    retransmits="$(awk '
        $1=="Tcp:" && !index_tcp {for(i=2;i<=NF;i++) if($i=="RetransSegs") index_tcp=i; next}
        $1=="Tcp:" && index_tcp {print $index_tcp+0; exit}' /proc/net/snmp)"
    diagnostics_limited awk '
        NR>2 && NF>=17 {rx_error+=$4; rx_drop+=$5; tx_error+=$12; tx_drop+=$13}
        END {printf "{\"rx_errors\":%.0f,\"rx_drops\":%.0f,\"tx_errors\":%.0f,\"tx_drops\":%.0f}\n",rx_error,rx_drop,tx_error,tx_drop}' /proc/net/dev |
        jq -ce --argjson tproxy "$SB_TPROXY_INBOUND_PORT" --argjson dns "$SB_DNS_INBOUND_PORT" \
            --argjson clash "$SB_CLASH_API_CONTROLLER_PORT" \
            --argjson tp "$tproxy_listening" --argjson dp "$dns_listening" --argjson cp "$clash_listening" \
            --argjson retransmits "${retransmits:-null}" --argjson lan "$(diagnostics_interface lan)" --argjson wan "$(diagnostics_interface wan)" \
            --argjson cc "$(diagnostics_proc_number /proc/sys/net/netfilter/nf_conntrack_count)" \
            --argjson cm "$(diagnostics_proc_number /proc/sys/net/netfilter/nf_conntrack_max)" \
            '{status:"PASS",interface_totals:.,configured_ports:{tproxy:$tproxy,dns:$dns,clash:$clash},port_present:{tproxy_tcp:$tp,dns_udp:$dp,clash_tcp:$cp},lan:$lan,wan:$wan,tcp_retransmits:$retransmits,conntrack:{count:$cc,max:$cm},lan_path_verified:false}' > network-statistics.json
    if [ -s "$PIN_GUARD_EVENTS_FILE" ]; then
        diagnostics_limited cat "$PIN_GUARD_EVENTS_FILE" |
            jq -ce 'arrays | {status:"PASS",recorded_switches:length,last_switch_epoch:([.[].time|numbers]|max),current_failures:null}' > pinguard.json.new &&
            mv pinguard.json.new pinguard.json
    fi
    local cache_count rulesets
    # Count without writing names to disk or opening the rule-set bodies.
    cache_count="$(diagnostics_limited find "$TMP_RULESET_FOLDER" -maxdepth 1 -type f | wc -l)"
    if [ -f "$DIAG_CONFIG" ]; then
        rulesets="$(head -c 1048576 "$DIAG_CONFIG" | jq -ce '[.route.rule_set[]? | .type] |
        {inline:map(select(.=="inline"))|length,local:map(select(.=="local"))|length,remote:map(select(.=="remote"))|length}')"
    fi
    jq -cn --argjson counts "${rulesets:-null}" --argjson cache "$cache_count" \
        '{status:(if $counts==null then "UNKNOWN" else "PASS" end),by_type:$counts,cache_files:$cache,match_verified:false}' > rulesets.json
}

diagnostics_collect_logs() {
    local history='null' log_end end_leaf end_id
    if [ -f "$POSTQ_LOG_FILE" ]; then
        history="$(diagnostics_limited tail -c 262144 "$POSTQ_LOG_FILE" | tail -n 500 | diagnostics_log_counts)"
    fi
    log_end="$(diagnostics_system_log_counts)"
    jq -cn --argjson history "$history" --argjson start "$(cat "$DIAG_JOB/log-start.json")" --argjson end "$log_end" \
        '{status:(if $history==null and $start==null and $end==null then "UNKNOWN" else "PASS" end),historic_counts:$history,system_log_start_counts:$start,system_log_end_counts:$end,
          limitations:["OVERLAPPING_CATEGORIES","RING_BUFFER_SNAPSHOTS","NO_CONNECTION_CORRELATION"]}' > http2-errors.json
    printf '%s\n' 'Journal messages are omitted. See http2-errors.json for category counts.' > logs-masked.txt
    DIAG_SNAPSHOT_END="$(diagnostics_snapshot)"
    if [ -z "$DIAG_SNAPSHOT_END" ]; then
        jq '. + {end_status:"UNKNOWN"}' active-outbound.json > active-outbound.json.new
    elif [ -z "$DIAG_SNAPSHOT_START" ]; then
        jq '. + {end_status:"PASS",end_outbound_id:"host-1",selector_changed:null}' active-outbound.json > active-outbound.json.new
    elif [ "$DIAG_SNAPSHOT_END" = "$DIAG_SNAPSHOT_START" ]; then
        jq '. + {end_status:"PASS",end_outbound_id:"host-1",selector_changed:false}' active-outbound.json > active-outbound.json.new
    else
        end_leaf="$(printf '%s' "$DIAG_SNAPSHOT_END" | jq -r .tag)"
        end_id=host-2
        [ "$end_leaf" != "$DIAG_LEAF" ] || end_id=host-1
        jq --arg id "$end_id" '. + {end_status:"PASS",end_outbound_id:$id,selector_changed:true}' active-outbound.json > active-outbound.json.new
    fi
    mv active-outbound.json.new active-outbound.json
}

diagnostics_summary() {
    local state="$1" result="$2" file
    jq -cn \
        --slurpfile outbound active-outbound.json --slurpfile dns dns-tests.json --slurpfile services service-tests.json \
        --slurpfile connectivity connectivity.json --slurpfile transport transport-tests.json \
        '[{id:"outbound",status:($outbound[0].status//"UNKNOWN")},
          {id:"dns",status:($dns[0].status//"UNKNOWN")},
          {id:"services",status:($services[0].status//"UNKNOWN")},
          {id:"connectivity",status:($connectivity[0].status//"UNKNOWN")},
          {id:"transport",status:($transport[0].status//"UNKNOWN")}]' > "$DIAG_JOB/summary.new"
    mv "$DIAG_JOB/summary.new" "$DIAG_JOB/summary.json"
    {
        printf 'PostQ extended diagnostics\nJob state: %s\nResult: %s\n\n' "$state" "$result"
        printf '%s\n' 'Read the archive before sharing it. The archive is stored locally and is unencrypted.'
        printf '%s\n' 'Router DNS and HTTPS HEAD cannot verify LAN traffic, video playback, MTProto or full service functionality.'
        printf '%s\n' 'The availability of the subscription, whitelisting and the root cause of transport errors are undetermined.'
        printf '%s\n\n' 'HTTP, TLS and tunnel overhead may exceed the measured response payload.'
        jq -r '.[]|.id + ": " + .status' "$DIAG_JOB/summary.json"
    } > summary.txt
    {
        printf '%s\n' 'PostQ support data (allowlisted fields)'
        for file in system.json core-info.json config-masked.json pinguard.json rulesets.json; do
            printf '\n%s\n' "$file"
            cat "$file"
        done
    } > support-report.txt
}
