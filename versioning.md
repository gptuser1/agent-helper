# 版本号机制：0x000000ff + 构建号

自用出包的统一版本号规范。**不照搬上游项目的 tag 编码**，也不依赖 commit 总数——
前者要维护 tag，后者在老 tag / 重跑 / 多分支下会回退（实测见下）。用 CI 构建号最稳。

> **要用现成实现？** 本仓库的 `foxbuild.yml` 已在 `Derive version` 步骤内置了完整实现，
> 自用项目直接套这个模板即可。本文负责讲清**设计依据与约束**。
> 以后所有自用的包都从 `foxbuild` workflow 出，workflow 名与文件名都固定，不要改。

## 设计出发点

| | ConnectBot 那套 | 我们 |
|---|---|---|
| 有没有 CI 构建号 | 没有（版本号只能从 tag 派生） | 有 `github.run_number`，workflow 每次运行递增 |
| tag 情况 | 严格维护 `vX.Y.Z` | fork 仓库大多无 tag，或只有滚动的 `ci-latest` |
| 版本号要单调 | 靠编码公式保证 | 构建号本身就单调，不需要公式 |
| 包名 | 沿用上游 | 一律加 `.forkbyfox` 等后缀，是全新包，无旧 versionCode 包袱 |

结论：**锚定 CI 构建号 + 固定基址偏移**，不锚定 tag，也不锚定 commit 数。

## 版本号规则

### versionCode（单调整数，用于 Android 等）

```
versionCode = 0x000000ff + github.run_number
            = 255 + 构建号
```

- `github.run_number` 是 **foxbuild 这个 workflow** 每次运行的递增序号，严格单调、
  永不倒退；加固定偏移后仍单调。
- 从 **256**（0x100）起算：`run_number=1` → `versionCode=256`。
- `0x000000ff` 是约定的**基址偏移**：高位段保留，0~255 空出。不要改成别的数，
  否则已有产物的版本号会失去连续性。
- 上限：Android 硬上限 2^31-1 = 2_147_483_647，减去 255 得 **2_147_483_392** 个构建，
  远达不到，不用担心。
- 不依赖任何 tag：fork 仓库 clone 下来直接进 foxbuild 就能出版本号。

### versionName（人类可读，用于追溯）

```
versionName = <git describe> -ci.<build>
```

- `git describe --tags --always --long --abbrev=8`：
  - 有 `v*` tag：`v1.11.3-6-gabc12345`
  - 只有 `ci-latest`：`ci-latest-7-g5bf9d566`
  - 无 tag：`g3d7dcb9c`（`--always` 用短 hash 兜底）
  - `--long` 保证即使在 tag 上也带 commit 偏移，不重名。
- 再拼 `-ci.<构建号>`，一眼看出是哪个构建。

例：`v1.11.3-6-gabc12345-ci.42`

## 为什么不用 commit 总数 / ci-latest（踩过的坑）

**commit 总数**（`git rev-list --count HEAD`）看似单调，实测五种回退场景：

| 场景 | 回退情况 |
|------|---------|
| CI 在老 tag 上触发 | v0.1.0 处数是 1、v1.0.0 处是 3，都小于 HEAD |
| 同 commit 重复构建 | 数不变 → versionCode 相同，Android 装不上 |
| 浅克隆 depth 1 | 数变成 1（`fetch-depth: 0` 可规避这一条） |
| reset / rebase 砍历史 | HEAD~3 后从 5 掉到 2 |
| 切到不同分支构建 | 真实仓库 connectbot HEAD=3227 vs master=3416、termlib 529 vs 615 |

前两条和最后一条是日常操作，不是边缘情况，所以弃用。

**ci-latest 当锚点**三个硬伤：

1. versionCode 会倒退（fork 带 `v1.11.3` 时是千万级，切 ci-latest 掉到个位数）。
2. 锚点选取不确定：v* 和 ci-latest 共存时 `git describe` 选最近的，会在两套编码间横跳。
3. ci-latest 可能不在祖先链上（别的分支构建 / force push 后分叉），describe 找不到。

根因：tag 是滚动的、可删、可分叉，拿它当单调版本号的基础，和"单调递增"自相矛盾。

## 约束（改动前先读）

- **一个包一个发布 workflow**：`run_number` 只在单个 workflow 内递增。我们用统一的
  `foxbuild`，前提天然满足；别给同一包加第二个发布 workflow。
- **workflow 名固定 foxbuild**：`run_number` 跟 workflow 绑定，改名 = 从 1 重算。
  定下来就别再改 workflow 名或文件名，否则已有产物的版本号连续性会断。
- **versionCode 只认基址 + 构建号**：不要在它上面叠加 tag 语义或 commit 偏移，
  否则重新引入倒退风险。单调性由构建号独占保证。
- **基址 0x000000ff 不变**：写死在脚本里，不要每次现想。
- **versionName 里 tag 只是装饰**：tag 缺失/分叉都不影响版本号生成（`--always` 兜底），
  它只提供追溯信息，不参与单调性。
- **Checkout 用 fetch-depth: 0**：让 describe 拿到完整历史和 tag，versionName 更准确。
  即使漏了也不致命——会兜底成短 hash，versionCode 仍正常。
- **每次构建唯一**：构建号由 GitHub 分配，不要手动改 `run_number`，不要复用旧构建号。
- **本地调试**：`GITHUB_ENV` / `RUN_NUMBER` 不存在时脚本只打印，不写入。

## 现成实现（foxbuild.yml 的 Derive version）

```bash
set -euo pipefail

# versionCode = 基址 0x000000ff (255) + CI 构建号，本 workflow 内严格递增
VERSION_CODE=$(( 0x000000ff + RUN_NUMBER ))   # RUN_NUMBER = ${{ github.run_number }}

# versionName = git 追溯描述 + 构建号，无 tag 也能兜底
DESC="$(git describe --tags --always --long --abbrev=8 2>/dev/null || echo "nogit")"
VERSION_NAME="${DESC}-ci.${RUN_NUMBER}"

echo "VERSION_CODE=$VERSION_CODE"
echo "VERSION_NAME=$VERSION_NAME"
if [[ -n "${GITHUB_ENV:-}" ]]; then
  { echo "VERSION_CODE=$VERSION_CODE"; echo "VERSION_NAME=$VERSION_NAME"; } >> "$GITHUB_ENV"
fi
```

这段在 `foxbuild.yml` 里已经内置，自用项目直接套模板，不用自己抄。

## 各生态的落地方式

机制相同，只是把 `VERSION_CODE` / `VERSION_NAME` 落到不同字段：

| 生态 | 挂载点 |
|------|--------|
| Android | `versionCode`/`versionName` 注入 merged manifest，或构建脚本读取环境变量 |
| Node / npm | `npm version "$VERSION_NAME" --no-git-tag-version` 写进 `package.json` |
| Python | 构建前注入 `pyproject.toml` 的 `version` 或包的 `__version__` |
| Go | `go build -ldflags "-X main.version=$VERSION_NAME"` |
| Docker / 镜像 | `docker build -t repo/app:"$VERSION_NAME"` |
| 通用产物 | 文件名 / artifact 名带 `$VERSION_NAME`，或写一份 `version.txt` 随产物发布 |

> 非 GitHub Actions 场景（GitLab CI、本地脚本等）没有 `github.run_number`，用各自 CI
> 的构建序号变量替代（如 GitLab 的 `CI_PIPELINE_IID`），套同一套基址偏移；关键是找
> 一个**同一发布 workflow 内单调递增**的数，而不是去解析 tag 或数 commit。

## 接入步骤（迁到 foxbuild）

1. 把项目的发布 workflow 换成 `foxbuild.yml`，确认 workflow 名是 `foxbuild`，
   Checkout 带 `fetch-depth: 0`。
2. 删掉项目里写死的版本号（manifest / package.json / 配置文件），避免冲突。
3. Derive version 步骤保持原样（项目无关），确认 `RUN_NUMBER` 接的是本平台构建号
   （GitHub Actions 是 `${{ github.run_number }}`）。
4. Publish 步骤把 `VERSION_NAME` / `VERSION_CODE` 写进 release notes。
5. 跑一次构建，确认 versionCode 从 256 起、versionName 形如
   `v1.11.3-6-gabc12345-ci.42`（或无 tag 时 `g3d7dcb9c-ci.42`）。
