#!/usr/bin/env bash
# NAT 资源限制（systemd）：共享 CPU slice 与 UDP 限速脚本，全部用桩命令离线验证
set -uo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TEST_ROOT=$(mktemp -d); trap 'rm -rf "$TEST_ROOT"' EXIT
fail() { echo "not ok - $*" >&2; exit 1; }
pass() { echo "ok - $*"; }

BIN="$TEST_ROOT/bin"; mkdir -p "$BIN"
cat >"$BIN/systemctl" <<'EOS'
#!/bin/bash
echo "systemctl $*" >>"$STUB_LOG"
case "$1" in
    is-active) exit 0 ;;
    show) [[ "$*" == *MainPID* ]] && echo 4242; exit 0 ;;
esac
exit 0
EOS
cat >"$BIN/nft" <<'EOS'
#!/bin/bash
if [[ "$*" == "-n list tables" ]]; then exit 0; fi
if [[ "$1" == "-f" ]]; then cat >>"$NFT_LOG"; exit 0; fi
exit 0
EOS
chmod +x "$BIN"/*
export PATH="$BIN:$PATH" STUB_LOG="$TEST_ROOT/systemctl.log" NFT_LOG="$TEST_ROOT/nft.log"

export SONGBOX_SOURCE_ONLY=1 SONGBOX_CFG_DIR="$TEST_ROOT/etc/vless-reality"
export MUSICBOX_TEST_SYSTEMD_DIR="$TEST_ROOT/systemd"
mkdir -p "$SONGBOX_CFG_DIR" "$MUSICBOX_TEST_SYSTEMD_DIR"
# shellcheck source=../musicbox.sh
source "$ROOT_DIR/musicbox.sh"
# shellcheck disable=SC2034  # 供被 source 的函数读取
DISTRO=debian
_log() { :; }
svc() { [[ "$1" == status ]] && return 0; return 0; }
touch "$SYSTEMD_DIR/$SB_SVC.service" "$SYSTEMD_DIR/$REALM_SVC.service" "$SYSTEMD_DIR/vless-snell-v6.service"

set_systemd_cpu_quota 60 >/dev/null 2>&1 || fail "enabling the CPU quota failed"
grep -qx 'CPUQuota=60%' "$SYSTEMD_DIR/$MB_SLICE" || fail "slice does not carry CPUQuota=60%"
for s in "$SB_SVC" "$REALM_SVC" vless-snell-v6; do
    grep -qx "Slice=$MB_SLICE" "$SYSTEMD_DIR/$s.service.d/90-musicbox-slice.conf" || fail "$s not moved into the slice"
done
[[ "$(_systemd_cpu_quota_saved)" == 60 ]] || fail "saved quota not readable"
grep -q "systemctl restart $SB_SVC" "$STUB_LOG" || fail "running services were not restarted"
pass "CPU quota puts Sing-box, Realm and Snell into one capped slice"

touch "$SYSTEMD_DIR/vless-snell.service"
_systemd_cpu_attach vless-snell
[[ -f "$SYSTEMD_DIR/vless-snell.service.d/90-musicbox-slice.conf" ]] || fail "new service not attached"
_systemd_cpu_attach vless-watchdog
[[ ! -e "$SYSTEMD_DIR/vless-watchdog.service.d" ]] || fail "watchdog must stay outside the slice"
pass "services created later join the slice automatically"

set_systemd_cpu_quota 0 >/dev/null 2>&1 || fail "disabling failed"
[[ ! -e "$SYSTEMD_DIR/$MB_SLICE" ]] || fail "slice file left behind"
ls "$SYSTEMD_DIR"/*.service.d/90-musicbox-slice.conf >/dev/null 2>&1 && fail "drop-ins left behind"
pass "disabling removes the slice and all drop-ins"

# UDP 限速：生成的 systemd 脚本能独立读取 Sing-box 配置并下发 nft 规则
jq -n '{inbounds:[{type:"hysteria2",listen_port:4443},{type:"tuic",listen_port:4444},{type:"vless",listen_port:443}]}' >"$SB_CONFIG"
_write_udp_limit_systemd 50 100 "" >"$TEST_ROOT/udp.sh"
bash -n "$TEST_ROOT/udp.sh" || fail "generated UDP limit script has syntax errors"
bash "$TEST_ROOT/udp.sh" start || fail "UDP limit script failed"
grep -q 'udp dport { 4443, 4444 } limit rate over 6250000 bytes/second' "$NFT_LOG" || fail "receive limit rule missing"
grep -q 'udp sport { 4443, 4444 } limit rate over 12500000 bytes/second' "$NFT_LOG" || fail "send limit rule missing"
grep -q 'dport { 443' "$NFT_LOG" && fail "TCP-only inbound must not be limited"
pass "systemd UDP limit script limits only TUIC / Hysteria2 ports"

export MUSICBOX_TEST_UDP_LIMIT_SCRIPT="$TEST_ROOT/udp.sh"
[[ "$(_udp_limit_saved)" == "50 100" ]] || fail "saved UDP rates not readable on systemd"
pass "UDP limit settings are read back on systemd"

echo "all NAT limit tests passed"
