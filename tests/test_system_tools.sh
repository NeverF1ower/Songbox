#!/usr/bin/env bash
# shellcheck disable=SC2034  # RI_* 变量由被 source 的 _reinstall_build_args 读取
# 系统工具 / 重装模块的纯逻辑部分：SSH 受管段、换源改写、重装参数、Docker 配置合并
set -uo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TEST_ROOT=$(mktemp -d); trap 'rm -rf "$TEST_ROOT"' EXIT
fail() { echo "not ok - $*" >&2; exit 1; }
pass() { echo "ok - $*"; }

SSH_DIR="$TEST_ROOT/ssh"; mkdir -p "$SSH_DIR/sshd_config.d"
export SONGBOX_SOURCE_ONLY=1 SONGBOX_CFG_DIR="$TEST_ROOT/etc/vless-reality"
export MUSICBOX_TEST_SSHD_CONF="$SSH_DIR/sshd_config"
export MUSICBOX_TEST_DOCKER_DAEMON="$TEST_ROOT/docker/daemon.json"
mkdir -p "$SONGBOX_CFG_DIR"
# shellcheck source=../musicbox.sh
source "$ROOT_DIR/musicbox.sh"
_log() { :; }

#── SSH：受管段在最顶部、键可增改、Port 只保留一个 ──────────────────────────────
cat >"$SSH_DIR/sshd_config" <<CFG
# stock config
Include $SSH_DIR/sshd_config.d/*.conf
Port 22
PermitRootLogin no
PasswordAuthentication no
CFG
printf 'PasswordAuthentication no\nPort 2222\n' >"$SSH_DIR/sshd_config.d/50-cloud-init.conf"

_sshd_managed_set PermitRootLogin yes
_sshd_managed_set PasswordAuthentication yes
[[ "$(head -1 "$SSH_DIR/sshd_config")" == "$MB_SSHD_BEGIN" ]] || fail "managed block is not at the top"
[[ "$(_sshd_managed_get PermitRootLogin)" == yes ]] || fail "PermitRootLogin not stored"
_sshd_managed_set PermitRootLogin prohibit-password
[[ "$(grep -c "$MB_SSHD_BEGIN" "$SSH_DIR/sshd_config")" == 1 ]] || fail "managed block duplicated"
[[ "$(_sshd_managed_get PasswordAuthentication)" == yes ]] || fail "other managed keys were lost"
pass "SSH managed block stays unique at the top and keeps other keys"

# 模拟 ssh_change_port 的注释逻辑
for f in "$SSH_DIR/sshd_config" "$SSH_DIR"/sshd_config.d/*.conf; do
    awk -v b="$MB_SSHD_BEGIN" -v e="$MB_SSHD_END" '
        $0 == b {inb=1} $0 == e {inb=0; print; next}
        !inb && /^[[:space:]]*[Pp]ort[[:space:]]+[0-9]+/ {print "# (musicbox) " $0; next}
        {print}' "$f" >"$f.t" && cat "$f.t" >"$f"; rm -f "$f.t"
done
_sshd_managed_set Port 52022
if [[ -x /usr/sbin/sshd ]]; then
    ssh-keygen -q -t ed25519 -N '' -f "$SSH_DIR/hostkey" >/dev/null
    printf 'HostKey %s\n' "$SSH_DIR/hostkey" >>"$SSH_DIR/sshd_config"
    mkdir -p /run/sshd 2>/dev/null
    eff=$(/usr/sbin/sshd -T -f "$SSH_DIR/sshd_config" 2>&1) || fail "sshd rejected the config: $eff"
    [[ "$(awk '$1=="port"{print $2}' <<<"$eff" | paste -sd, -)" == 52022 ]] || fail "sshd listens on more than the new port: $(grep '^port' <<<"$eff")"
    grep -qx 'passwordauthentication yes' <<<"$eff" || fail "cloud-init drop-in still disables password login"
    grep -qx 'permitrootlogin without-password' <<<"$eff" || grep -qx 'permitrootlogin prohibit-password' <<<"$eff" ||
        fail "managed PermitRootLogin did not win"
    pass "real sshd honours the managed block over drop-ins and listens on one port"
else
    grep -q '^# (musicbox) Port 2222' "$SSH_DIR/sshd_config.d/50-cloud-init.conf" || fail "drop-in Port not commented"
    pass "drop-in Port lines are commented (sshd not installed, semantic check skipped)"
fi

#── 换源：Debian deb822 / Ubuntu ports / Alpine / 还原官方 ─────────────────────────
deb="$TEST_ROOT/debian.sources"
cat >"$deb" <<'SRC'
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main

Types: deb
URIs: http://security.debian.org/debian-security
Suites: trixie-security
Components: main
SRC
_mirror_rewrite_file "$deb" mirrors.aliyun.com
grep -qx 'URIs: http://mirrors.aliyun.com/debian' "$deb" || fail "debian archive not switched"
grep -qx 'URIs: http://mirrors.aliyun.com/debian-security' "$deb" || fail "debian-security not switched"
_mirror_rewrite_file "$deb" official
grep -qx 'URIs: http://deb.debian.org/debian' "$deb" || fail "debian archive not restored"
grep -qx 'URIs: http://security.debian.org/debian-security' "$deb" || fail "debian-security not restored"
pass "Debian deb822 sources switch to a mirror and back"

ubu="$TEST_ROOT/sources.list"
printf 'deb http://ports.ubuntu.com/ubuntu-ports noble main\ndeb http://archive.ubuntu.com/ubuntu noble main\n' >"$ubu"
_mirror_rewrite_file "$ubu" mirrors.ustc.edu.cn
grep -q 'mirrors.ustc.edu.cn/ubuntu-ports noble' "$ubu" && grep -q 'mirrors.ustc.edu.cn/ubuntu noble' "$ubu" ||
    fail "Ubuntu / ubuntu-ports not switched"
alp="$TEST_ROOT/repositories"
printf 'https://dl-cdn.alpinelinux.org/alpine/v3.22/main\nhttps://dl-cdn.alpinelinux.org/alpine/v3.22/community\n' >"$alp"
_mirror_rewrite_file "$alp" mirrors.tuna.tsinghua.edu.cn
[[ "$(grep -c 'mirrors.tuna.tsinghua.edu.cn/alpine/v3.22' "$alp")" == 2 ]] || fail "Alpine not switched"
pass "Ubuntu (incl. ARM ports) and Alpine sources switch hosts"

#── 重装参数 ─────────────────────────────────────────────────────────────────
args() { _reinstall_build_args | paste -sd'|' -; }
RI_TARGET=debian RI_VERSION=13 RI_USERNAME="" RI_PASSWORD="Secr3tPass" RI_SSH_KEY="" RI_SSH_PORT=52022 RI_HOSTNAME=node1
[[ "$(args)" == "debian|13|--password|Secr3tPass|--ssh-port|52022|--hostname|node1" ]] || fail "debian args: $(args)"
RI_TARGET=alpine RI_SSH_KEY="github:octocat" RI_SSH_PORT=22 RI_HOSTNAME=""
[[ "$(args)" == "alpine|--ssh-key|github:octocat" ]] || fail "alpine args: $(args)"
RI_TARGET=windows RI_IMAGE_NAME="Windows 11 Enterprise LTSC 2024" RI_ISO="" RI_LANG=zh-cn RI_RDP_PORT=33890 \
    RI_SSH_KEY="" RI_PASSWORD="Win-Pass9" RI_USERNAME=""
[[ "$(args)" == "windows|--image-name|Windows 11 Enterprise LTSC 2024|--lang|zh-cn|--rdp-port|33890|--allow-ping|--password|Win-Pass9" ]] ||
    fail "windows args: $(args)"
RI_TARGET=fnos RI_PASSWORD="abcdefgh" RI_RDP_PORT=""
[[ "$(args)" == "fnos|--password|abcdefgh" ]] || fail "fnos args: $(args)"
RI_TARGET=kali; [[ "$(args)" == "kali|--password|abcdefgh" ]] || fail "kali args: $(args)"
pass "reinstall arguments are built for Debian / Alpine / Windows / fnOS / Kali"

#── Docker daemon.json 合并（无 docker 时只写文件）──────────────────────────────
check_cmd() { [[ "$1" == docker ]] && return 1; command -v "$1" >/dev/null 2>&1; }
docker_daemon_set_logrotate >/dev/null 2>&1 || fail "logrotate merge failed"
MB_MIRROR="https://mirror.example.com" _docker_daemon_merge '. + {"registry-mirrors":[env.MB_MIRROR]}' quiet ||
    fail "mirror merge failed"
jq -e '."log-opts"."max-size" == "20m" and ."registry-mirrors"[0] == "https://mirror.example.com"' \
    "$MUSICBOX_TEST_DOCKER_DAEMON" >/dev/null || fail "daemon.json content wrong: $(cat "$MUSICBOX_TEST_DOCKER_DAEMON")"
pass "daemon.json merges keep earlier settings"

#── 系统内核参数：键名都存在于常见内核 ────────────────────────────────────────
while read -r key _; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    [[ -e "/proc/sys/${key//.//}" ]] || fail "unknown sysctl key: $key"
done < <(_mb_system_sysctl_body)
pass "system kernel parameters use valid sysctl keys"

echo "all system tool tests passed"
