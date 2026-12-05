#!/usr/bin/env bash
# GitHub 镜像测速选优——每次拉仓库前跑一下，自动挑当前最快可用的镜像。
#
# 候选来源（每次现取，不写死排名）:
#   1. 在线节点池 hubp.tbedu.top/nodes.json （hubporg/ghproxy-extension 维护，80+ 节点）
#   2. 本地兜底列表（在线源拉不到时用）
# 已排除 gh.bytes.dpdns.org/0x3f99
#
# 用法:
#   ./gh-mirror.sh                          # 只测速，输出排名 + 最优镜像
#   ./gh-mirror.sh gptuser1/red-moon        # 测速后用最优镜像 clone
#   ./gh-mirror.sh https://github.com/u/r   # 同上，接受完整 URL
#   ./gh-mirror.sh git@github.com:u/r       # 同上，接受 SSH URL
#
# clone 后: 若仓库属于 MY_ACCOUNTS 里的账号，自动把 remote 切回 SSH；
#           非本账号项目保持镜像 URL 不动（避免用我们的 key 访问别人的仓库）。
#
# 镜像用法是前缀拼接:  <镜像><完整 GitHub URL>

set -u

NODE_POOL="https://hubp.tbedu.top/nodes.json"
# 只留实测稳定可用的两个；其余（超时/404/403）已失效，不要加回来。
FALLBACK=(
  "https://ghfast.top/"
  "https://gh-proxy.com/"
)

# 探测目标: 稳定的小 raw 文件。小文件下耗时≈延迟，正好反映 clone 的握手体验。
PROBE="https://raw.githubusercontent.com/connectbot/connectbot/main/README.md"
TIMEOUT=8          # 单节点 curl 超时上限
WAIT_LIMIT=2       # 探测阶段整体等待上限：到点就用已返回的节点选优，不等长尾
PARALLEL=12        # 节点多，并发要限流，别把人家打挂

# clone 后自动切回 SSH 的账号。只有这些账号下的项目才切；其他保持镜像 URL。
# 要加账号空格分隔写进来即可，如: MY_ACCOUNTS=(gptuser1 my-org)
MY_ACCOUNTS=(gptuser1)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 1. 取在线节点池，转成 https://域名/ 形式；失败则用本地兜底
mapfile -t mirrors < <(
  curl -sL --max-time 10 "$NODE_POOL" 2>/dev/null \
    | grep -oE '"[^"]+"' | tr -d '"' \
    | grep -E '^[a-zA-Z0-9._-]+\.[a-zA-Z]{2,}(/[a-zA-Z0-9._-]+)*$' \
    | grep -v 'gh.bytes.dpdns.org' \
    | sed 's#^#https://#; s#$#/#' \
    | sort -u
)
if [ "${#mirrors[@]}" -eq 0 ]; then
  echo "在线节点池拉取失败，使用本地兜底列表" >&2
  mirrors=("${FALLBACK[@]}")
fi

# 2. 并发探测（分批限流），整体最多等 WAIT_LIMIT 秒，到点用已返回的节点选优
timeout -k 1 "$WAIT_LIMIT" \
  xargs -P "$PARALLEL" -I{} bash -c '
    m="$1"
    read -r code t size spd <<<"$(curl -sL --max-time "$2" -o /dev/null \
      -w "%{http_code} %{time_total} %{size_download} %{speed_download}" \
      "${m}$3" 2>/dev/null)"
    printf "%s %s %s %s %s\n" "$m" "${code:-000}" "${t:-99}" "${size:-0}" "${spd:-0}" > "$4/$(echo "$m" | md5sum | cut -c1-8)"
  ' _ {} "$TIMEOUT" "$PROBE" "$tmp" \
  < <(printf '%s\n' "${mirrors[@]}") 2>/dev/null || true

printf '%-42s %-6s %-9s %s\n' "镜像" "HTTP" "耗时" "速度"
ok=0
: > "$tmp/ranked"
for m in "${mirrors[@]}"; do
  key=$(echo "$m" | md5sum | cut -c1-8)
  [ -f "$tmp/$key" ] || continue
  read -r mu code t size spd < "$tmp/$key"
  [ "$code" = "200" ] || continue
  # 完整性校验: 返回体必须接近探测文件真实大小(5250B)，防代理返回错页/空壳
  [ "$size" -ge 5000 ] || continue
  printf '%-42s %-6s %-9s %s\n' "$m" "$code" "${t}s" "${spd}B/s"
  printf '%s %s\n' "$t" "$m" >> "$tmp/ranked"
  ok=$((ok + 1))
done

[ "$ok" -eq 0 ] && { echo "没有可用镜像，检查网络" >&2; exit 1; }

best=$(sort -n "$tmp/ranked" | head -1 | cut -d' ' -f2-)
echo
echo "可用 $ok/${#mirrors[@]} | 最优: $best"

if [ "$#" -gt 0 ]; then
  raw="$1"
  # 统一解析出 owner/repo，同时兼容 https URL、SSH URL、user/repo 三种写法
  case "$raw" in
    https://github.com/*)  spec="${raw#https://github.com/}" ;;
    http://github.com/*)   spec="${raw#http://github.com/}" ;;
    git@github.com:*)      spec="${raw#git@github.com:}" ;;
    */*)                   spec="$raw" ;;
    *) echo "仓库格式应为 user/repo 或完整 URL" >&2; exit 1 ;;
  esac
  spec="${spec%.git}"
  owner="${spec%%/*}"
  name="${spec##*/}"
  [ -n "$owner" ] && [ -n "$name" ] && [ "$owner" != "$spec" ] || {
    echo "仓库格式应为 user/repo 或完整 URL" >&2; exit 1;
  }

  repo_url="https://github.com/${spec}"
  url="${best}${repo_url}.git"
  echo "克隆: $url"
  git clone "$url" "$name" || exit 1

  # 仅当仓库属于自己账号时，才把 remote 切回 SSH（别人的仓库别用我们的 key）
  mine=0
  for a in "${MY_ACCOUNTS[@]}"; do
    [ "$owner" = "$a" ] && { mine=1; break; }
  done
  if [ "$mine" -eq 1 ]; then
    ssh_url="git@github.com:${spec}.git"
    git -C "$name" remote set-url origin "$ssh_url"
    echo "remote 已切回 SSH: $ssh_url"
  else
    echo "非本账号项目 ($owner)，remote 保持镜像 URL 不动"
    echo "  如需切 SSH，手动执行: git -C $name remote set-url origin git@github.com:${spec}.git"
  fi
fi
