# komari-ios

Komari 服务器监控的原生 SwiftUI iOS 客户端（iOS 17+）。Claude Code、Codex、Antigravity 都读这份。

## 产品

- 只给自己部署了探针的面板管理员用，没有游客模式。新功能都按“已登录管理员”设计。
- 添加面板首推扫码：面板装 `plugin/komari-app` 插件，后台“绑定 App”页出二维码，App 扫码领会话。
- 做界面先读 `~/.claude/skills/ui-design/SKILL.md`；本仓库的 `DESIGN.md` 优先，两者冲突先指出来。改了界面同步更新 `DESIGN.md`。

## 结构

- `project.yml`：XcodeGen 工程。
- `Packages/KomariKit`：面板接口和数据模型（Swift 包，有单元测试）。
- `App/`：界面和状态（`@Observable @MainActor`）。
- 面板接口：JSON-RPC `POST /api/rpc2`（`admin:*` 方法）+ REST（`{status, message, data}`）。拿不准的接口去读 komari / komari-agent 源码核对，别猜。

## 构建只在云端

- 这台服务器跑不了 Xcode 和 Swift，不要在本地编译，也不要装工具链。推分支开 PR，GitHub Actions 跑（`.github/workflows/build.yml`，借鉴 T3 Code，用户定的）：先在 Linux 上跑 Plan 决定这轮干什么，没事可做就不排 mac；PR 上 macOS 机器模拟器编译，KomariKit 单元测试同时在 Linux 机器上跑。只改 `.md` 不触发 CI。
- KomariKit 只能用 Foundation（网络相关的放在 `#if canImport(FoundationNetworking)` 后面），别引入 Apple 专有框架，不然 Linux 上的单元测试跑不了。
- 截图只手动跑：`gh workflow run build.yml --ref <分支> -f screenshots=true -f shots="35 36 37"`（只截点名的编号，改了哪些页面就写哪些；不填 shots 就全截，慢的时候一张要一分多钟）。要看 iPad 加 `-f device="iPad Pro 13"`（写模拟器名字的开头就行）。改了界面的 PR 合并前跑一次看。
- 预览包（用户定的，2026-12-15 起合集打）：PR 加标签 `🚀 预览包`。所有带这个标签的 PR 合成**一个**合集预览包：`preview-batch.yml` 在 main 最新提交上按编号依次合进它们（叠在下面没打标签的 PR 会一起带上；冲突的、改了 `.github/workflows/` 的跳过并在 PR 下说明），推到分支 `preview-batch`，在那个分支上跑 `build.yml`（带 `preview_batch`）打一个免签 IPA，发成预发布 `preview`（固定链接 `releases/tag/preview`，不算正式版、不占版本号），正文是每个 PR 的“要试”清单（摘自 PR 描述里的 `## 要试` 一节）。带标签的 PR 推新提交、关掉、去标签都会重打；PR 自己的 CI 不再打包。脚本是 `scripts/preview-batch.sh`，四个项目（Keel、Tempo、komari-ios、Beam）同一份，改了一起改。手动：`gh workflow run preview-batch.yml [-f force=true] [-f exclude="68"]`。
  - 动效、手感这类截图看不出的改动：PR 描述写好 `## 要试`（在哪个页面、做什么操作、应该看到什么），打上标签；包好了把链接和清单一起发给用户，用户回“#71 行、#68 不行”，行的再合并。旧的单个预览包 `pr-<编号>` 由 `preview-cleanup.yml` 在 PR 关掉时删掉。
- `pr-size.yml` 按改动行数给 PR 打 `size/XS`…`size/XL` 标签。
- 仓库没开自动合并，也没有必需检查：`gh pr merge --auto` 会不等检查立刻合并。等 `gh pr checks` 全绿、Codex 审查的评论也处理完（见全局规则）再 `gh pr merge --squash`。
- 攒着发版：合并不打包。每天日本时间 21:00 定时跑一轮，main 上自上一个正式版以来有改动（不算文档和工作流）才打未签名 IPA，编译和 KomariKit 单元测试都过了才由 Linux 上的 `release` 任务发 GitHub Release（查最新正式版出错就停，不退回初始版本号）；用户要马上出版就 `gh workflow run build.yml --ref main`。Release 一出来就把下载链接发给用户。
- 截图用演示数据：启动参数 `-demo -demo-screen <页面>`，页面就绪后调 `LaunchOptions.signalReady()`。新页面要在 `LaunchOptions.Screen`、`AdminRoute.demoPath` 登记，并在 `scripts/screenshots.sh` 加一行。用 `gh run download` 取截图来看。
- mac 机器常排队：任务一步没跑就以 cancelled / abandoned 结束是没分到机器，`rerun-stranded.yml` 会在 Linux 上自动重跑（`scripts/rerun-stranded.sh`），一般不用手动。同一分支推新提交会自动取消旧的那轮。
- mac 任务默认跑在 `xcode-27` 镜像（iOS 27 SDK）。别退回 `macos-26`：旧 SDK 链接的包在 iOS 27 上右滑返回时大标题一开始就消失。

## 约定

- 网页终端用 Ghostty 的 libghostty-vt（官方 XCFramework，和 T3 Code 同版本），渲染层移植自 T3 Code（`App/Views/Terminal/`，MIT）。二进制不进仓库，`scripts/fetch-ghostty.sh` 按版本和哈希下载到 `Vendor/`，CI 编译前会跑；升级时改脚本里的版本和哈希。
- 仓库是公开的：代码、提交、截图里不放面板地址、token、个人邮箱。管理员的 agent token 不显示、不保存、不打日志。
