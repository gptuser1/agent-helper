# Agent 工作约定

给 agent 的元指令：理解意图、少走弯路、按下面的原则做事。

## 一、开发哲学

- **借力 CI**：**编译验证一律上 CI**。本地环境指望不上（工具链缺、下载失败、网络断），
  不要把本地编译当成兜底，也不要在本地反复重试。
  - 改动后开一个 `ci/**` 临时分支，放 `ci-check.yml`（本仓库同名模板），push 触发编译检查。
  - 只验证"能否编过"就跑 `compileDebugKotlin`，不打包、不碰 native，几分钟出结论。
  - 确认无害后合回主分支，删掉临时分支。出包仍走 `ci-build`。
- **不轮询**：设计上避免定时 `every` 轮询。改用事件驱动、按需请求、启动握手。
- **能临时不全局**：git 配置能用 `git -c ...` 临时注入，就不写全局（镜像 `insteadOf` 尤其如此）。
  临时 token 用完即弃，不落盘、不进配置。

## 二、交互风格

- 简洁直接，短句祈使。不要长篇铺垫，结论先行。
- 用户说"别动"就是别动；说"保留"就是保留。不要顺手重构无关代码。

## 三、Git 与提交

- **提交前检查 git 用户信息格式**：
  - `user.name` : `aa-bbb`
  - `user.email`: `aa@bbb`
  - 不符先改正再提交。
- **commit message**：
  - conventional commit
  - 不写 scope
  - 全英文
  - 内容分行：正文按要点分行写，不挤成一行
  - 例：

    ```
    feat: add time sync model
     - auto sync time from ntp servers
     - support multiple timezones
    ```

    无正文时单行即可，如 `fix: make setup idempotent`。
