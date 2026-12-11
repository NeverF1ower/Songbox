#!/usr/bin/env bash
# Realm 构建选择：按 libc / glibc 版本给出候选顺序（离线）
set -uo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TEST_ROOT=$(mktemp -d); trap 'rm -rf "$TEST_ROOT"' EXIT
fail() { echo "not ok - $*" >&2; exit 1; }
pass() { echo "ok - $*"; }

export SONGBOX_SOURCE_ONLY=1 SONGBOX_CFG_DIR="$TEST_ROOT/etc/vless-reality"
mkdir -p "$SONGBOX_CFG_DIR"
# shellcheck source=../musicbox.sh
source "$ROOT_DIR/musicbox.sh"

ARCH="" LIBC="" GV=""
uname() { if [[ "$1" == "-m" ]]; then echo "$ARCH"; else command uname "$@"; fi; }
_host_libc() { echo "$LIBC"; }
_host_glibc_version() { echo "$GV"; }

expect() {  # arch libc glibc expected...
    ARCH="$1"; LIBC="$2"; GV="$3"; shift 3
    local got want
    got=$(_realm_asset_candidates | tr '\n' ' ')
    want="$* "
    [[ "$got" == "$want" ]] || fail "[$ARCH/$LIBC/${GV:-none}] expected [$want] got [$got]"
}

# Oracle Linux 8 / 9、Ubuntu 22.04 on Ampere：不能用要求 glibc 2.38 的默认构建
expect aarch64 gnu 2.28 realm-aarch64-unknown-linux-gnu-glibc2.28.tar.gz realm-aarch64-unknown-linux-musl.tar.gz
expect aarch64 gnu 2.34 realm-aarch64-unknown-linux-gnu-glibc2.28.tar.gz realm-aarch64-unknown-linux-musl.tar.gz
expect aarch64 gnu 2.35 realm-aarch64-unknown-linux-gnu-glibc2.28.tar.gz realm-aarch64-unknown-linux-musl.tar.gz
pass "Oracle ARM style hosts prefer the glibc 2.28 build"

expect aarch64 gnu 2.39 realm-aarch64-unknown-linux-gnu.tar.gz realm-aarch64-unknown-linux-gnu-glibc2.28.tar.gz realm-aarch64-unknown-linux-musl.tar.gz
expect x86_64 gnu 2.41 realm-x86_64-unknown-linux-gnu.tar.gz realm-x86_64-unknown-linux-gnu-glibc2.28.tar.gz realm-x86_64-unknown-linux-musl.tar.gz
expect x86_64 gnu 2.36 realm-x86_64-unknown-linux-gnu-glibc2.28.tar.gz realm-x86_64-unknown-linux-musl.tar.gz
pass "new glibc hosts keep the default build first with fallbacks"

expect aarch64 musl "" realm-aarch64-unknown-linux-musl.tar.gz
expect x86_64 gnu 2.17 realm-x86_64-unknown-linux-musl.tar.gz
expect x86_64 gnu "" realm-x86_64-unknown-linux-musl.tar.gz
expect armv7l gnu 2.31 realm-armv7-unknown-linux-gnueabihf-glibc2.28.tar.gz realm-armv7-unknown-linux-musleabihf.tar.gz
pass "musl, very old glibc and ARMv7 hosts get runnable builds"

ARCH=riscv64 LIBC=gnu GV=2.39
_realm_asset_candidates >/dev/null && fail "unsupported architecture must not produce candidates"
pass "unsupported architectures are rejected"

echo "all Realm asset selection tests passed"
