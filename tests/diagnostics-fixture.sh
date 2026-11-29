#!/bin/sh

# Standalone fixture: the archive is generated from synthetic data, offline.
set -eu
repo="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
source_dir="${POSTQ_SRC:-$repo/postq/files}"
. "$source_dir/usr/lib/diagnostics.sh"
. "$source_dir/usr/lib/diagnostics_checks.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
umask 077
POSTQ_VERSION=test
DIAG_JOB="$work/job.1234567890"
mkdir -p "$DIAG_JOB/report" "$work/unpacked"

leaf="$(diagnostics_resolve_selector section <<'JSON'
{"proxies":{"section":{"type":"Selector","now":"auto"},"auto":{"type":"URLTest","now":"nested"},"nested":{"type":"Selector","now":"sentinel-tag"},"sentinel-tag":{"type":"VLESS"}}}
JSON
)"
printf '%s' "$leaf" | jq -e '.mode=="auto" and .tag=="sentinel-tag"' >/dev/null
printf '%s' '{"proxies":{"section":{"type":"Selector","now":"leaf"},"leaf":{"type":"VLESS"}}}' |
    diagnostics_resolve_selector section | jq -e '.mode=="manual"' >/dev/null
if printf '%s' '{"proxies":{"section":{"type":"Selector","now":"section"}}}' | diagnostics_resolve_selector section; then
    exit 1
fi
if printf '%s' '{"proxies":{}}' | diagnostics_resolve_selector section; then
    exit 1
fi

cd "$DIAG_JOB/report"
for name in $DIAG_MEMBERS; do
    printf '{"status":"SKIP","reason_code":"NOT_RUN"}\n' > "$name"
done
diagnostics_config_projection sentinel-tag > active-outbound.json <<'JSON'
{"outbounds":[{"tag":"sentinel-tag","type":"vless","server":"sentinel-secret.net","server_port":443,"uuid":"8a2860ad-6a97-463a-abbb-bddb5edc4abd","auth":{"nested":"sentinel-auth"},"transport":{"type":"xhttp","mode":"packet-up","uplink_http_method":"GET","uplink_data_placement":"header","session_placement":"cookie","uplink_chunk_size":4096,"no_sse_header":true,"headers":{"Cookie":"sentinel-cookie","X-Key":"sentinel-header"},"path":"/sentinel-path","xmux":{"max_concurrency":"8-16"}}}]}
JSON
jq -e '.transport=="xhttp" and .xhttp.uplink_method=="GET" and .xhttp.chunk_size==4096 and .xhttp.xmux_configured' active-outbound.json >/dev/null
printf '%s' '{"outbounds":[{"type":"vless","tag":"leaf","flow":"xtls-rprx-vision","tls":{"reality":{"enabled":true,"public_key":"sentinel-reality-key"}}}]}' |
    diagnostics_config_projection leaf | jq -e '.transport=="reality" and .flow=="xtls-rprx-vision"' >/dev/null
diagnostics_log_counts > http2-errors.json <<'LOG'
INTERNAL_ERROR received from peer https://sentinel-secret.net/token?sig=sentinel-token
DATA after END_STREAM Cookie: sentinel-cookie
EOF client 10.51.52.53 mac 01:23:45:67:89:01
Pin Guard 1/3 for sentinel-tag
timeout after 60s
LOG
jq -e '.internal_error==1 and .data_after_end_stream==1 and .eof==1 and .timeout==1 and .pin_guard==1' http2-errors.json >/dev/null
diagnostics_summary cancelled insufficient_data
diagnostics_pack cancelled 2026-11-29T00:00:00Z
tar -xzf "$DIAG_JOB/archive.tar.gz" -C "$work/unpacked"
cd "$work/unpacked"
printf '%s\n' manifest.json $DIAG_MEMBERS | LC_ALL=C sort > "$work/expected"
tar -tzf "$DIAG_JOB/archive.tar.gz" | LC_ALL=C sort > "$work/actual"
[ "$(cat "$work/expected")" = "$(cat "$work/actual")" ]
jq -e '.schema_version==1 and .state=="cancelled" and (.sha256|length)==17' manifest.json >/dev/null
jq -r '.sha256|to_entries[]|.value+"  "+.key' manifest.json | sha256sum -c - >/dev/null
if grep -ER 'sentinel-|8a2860ad|10\.51\.52\.53|01:23:45:67:89:01' .; then
    exit 1
fi
if [ "${1:-}" ]; then
    cp "$DIAG_JOB/archive.tar.gz" "$1"
fi
cd "$DIAG_JOB/report"
rm logs-masked.txt
ln -s "$work/actual" logs-masked.txt
if (diagnostics_pack cancelled 2026-11-29T00:00:00Z); then
    exit 1
fi
if printf '%s' '{bad json' | diagnostics_config_projection leaf >/dev/null 2>&1; then
    exit 1
fi
printf '%s\n' 'PASS: selector resolution, privacy projection, log classification and partial archive'

if [ "${POSTQ_DIAGNOSTICS_LIFECYCLE:-0}" != 1 ]; then
    exit 0
fi

# OpenWrt-only lifecycle fixture on a tmpfs mount. Mock the ubus authorization
# result and the network collector. Exercise the actual locks, state, archive
# and stream handler without sending any network requests.
DIAG_ROOT="$work/jobs"
DIAG_TTL=8
session=0123456789abcdef0123456789abcdef
foreign=fedcba9876543210fedcba9876543210

ubus() {
    case "$*" in
        *'"scope":"access-group"'*"$session"* | *"$session"*'"scope":"access-group"'* | *"$foreign"*)
            printf '{"access":true}\n' ;;
        *) printf '{"access":false}\n' ;;
    esac
}

config_get_value_or_default() { printf '%s' "$2"; }
diagnostics_collect_system() { sleep 1; }
diagnostics_collect_outbound() { :; }
diagnostics_collect_dns() { :; }
diagnostics_collect_services() { :; }
diagnostics_collect_network() { :; }
diagnostics_collect_logs() { :; }

one="$(diagnostics_dispatch diagnostics_start "$session")"
job="$(printf '%s' "$one" | jq -er '.job_id')"
diagnostics_dispatch diagnostics_start "$foreign" | jq -e '.error=="busy"' >/dev/null
diagnostics_dispatch diagnostics_status "$foreign" "$job" | jq -e '.error=="not_found"' >/dev/null
diagnostics_dispatch diagnostics_status 'invalid' | jq -e '.error=="forbidden"' >/dev/null
diagnostics_dispatch diagnostics_download "$foreign" "$job" | grep -q '^Status: 404'
diagnostics_dispatch diagnostics_cancel "$session" "$job" >/dev/null
retries=0
while [ "$(diagnostics_dispatch diagnostics_status "$session" "$job" | jq -r '.state')" != cancelled ]; do
    retries=$((retries + 1))
    [ "$retries" -lt 40 ]
    sleep 1
done
diagnostics_dispatch diagnostics_download "$session" "$job" > "$work/response"
sed -n '1p' "$work/response" | grep -q '^Content-Type: application/gzip'
grep -aq '^Cache-Control: no-store' "$work/response"
grep -aq '^X-Content-Type-Options: nosniff' "$work/response"
header_size="$(awk '{n+=length($0)+1} /^\r$/ {print n; exit}' "$work/response")"
dd if="$work/response" of="$work/download" bs=1 skip="$header_size" 2>/dev/null
tar -tzf "$work/download" | grep -q '^manifest.json$'
exec 7>"$DIAG_ROOT/$job/use.lock"
flock -n 7
diagnostics_dispatch diagnostics_delete "$session" "$job" | jq -e '.error=="busy"' >/dev/null
exec 7>&-
diagnostics_dispatch diagnostics_download "$session" "$job" > "$work/retry"
[ "$(sha256sum "$work/retry" | cut -d' ' -f1)" = "$(sha256sum "$work/response" | cut -d' ' -f1)" ] ||
    grep -aq '^Content-Type: application/gzip' "$work/retry"
sleep 9
diagnostics_dispatch diagnostics_status "$session" "$job" | jq -e '.error=="not_found"' >/dev/null
printf '%s\n' 'PASS: lifecycle, exclusive start, session isolation, cancellation, stream, retry and TTL'
