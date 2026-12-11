#!/bin/bash
#═══════════════════════════════════════════════════════════════════════════════
#  songbox → musicbox 迁移引导
#
#  项目已改名为 musicbox（完整脚本见同仓库 musicbox.sh）。
#  v0.1.x 的“检查脚本更新”仍会下载本文件；运行后自动下载 musicbox.sh，
#  校验后安装到 /usr/local/bin/musicbox.sh 并接管 mb / vless 快捷命令。
#  /etc/vless-reality 下的配置与各服务名保持不变，代理不会中断。
#═══════════════════════════════════════════════════════════════════════════════
# 以下三行供 v0.1.x 更新器识别（校验作者、脚本标识与版本号），本文件自身不使用
# shellcheck disable=SC2034
readonly VERSION="0.2.0"
# shellcheck disable=SC2034
readonly AUTHOR="NeverF1ower"
# shellcheck disable=SC2034
readonly SCRIPT_NAME="songbox"

set -u
[[ $EUID -eq 0 ]] || { echo "请使用 root 权限运行" >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "缺少 curl" >&2; exit 1; }

target="/usr/local/bin/musicbox.sh"
urls=(
    "https://raw.githubusercontent.com/NeverF1ower/musicbox/main/musicbox.sh"
    "https://raw.githubusercontent.com/NeverF1ower/Songbox/main/musicbox.sh"
)
tmp=$(mktemp) || exit 1
trap 'rm -f "$tmp"' EXIT

echo "  ▸ songbox 已改名为 musicbox，正在下载新版脚本..." >&2
ok=false
for u in "${urls[@]}"; do
    if curl -fsSL --connect-timeout 10 --max-time 120 -o "$tmp" "$u" 2>/dev/null &&
       head -1 "$tmp" | grep -q '^#!.*bash' &&
       grep -qx 'readonly AUTHOR="NeverF1ower"' "$tmp" &&
       grep -qx 'readonly SCRIPT_NAME="musicbox"' "$tmp" &&
       bash -n "$tmp" 2>/dev/null; then
        ok=true; break
    fi
done
if [[ "$ok" != true ]]; then
    echo "  ✗ 无法下载 musicbox.sh，请稍后重试，或手动执行:" >&2
    echo "    curl -fsSL -o musicbox.sh ${urls[0]} && bash musicbox.sh" >&2
    exit 1
fi
install -m 755 "$tmp" "$target" || { echo "  ✗ 写入 $target 失败" >&2; exit 1; }
echo "  ✓ 已安装 musicbox: $target（快捷命令 mb / vless）" >&2
exec "$target" "$@"
