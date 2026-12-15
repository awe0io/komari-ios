# Komari for iOS

[Komari](https://github.com/komari-monitor/komari) 服务器监控的原生 iOS 客户端，SwiftUI 编写，支持 iOS 17 及以上。

## 功能

- 添加多个 Komari 面板，在标题上点一下切换
- 服务器列表：在线状态、CPU / 内存 / 硬盘用量、实时网速，离线的沉到最后
- 服务器详情：实时数据、流量限额、负载历史图表（CPU、内存、硬盘、网络、负载、连接数）、三网延迟和丢包、系统信息、账单到期
- 扫码添加：面板装好插件后，扫一下后台的二维码就添加并登录，不用填地址和密码
- 首页一句话状态，长按服务器置顶、换图标（只存在本机）
- 桌面和锁屏小组件；执行命令时灵动岛显示进度
- 登录方式：扫码绑定、账号密码（支持两步验证，会话过期自动重新登录）、API Key。App 只给面板管理员用，没有游客模式
- 底栏“后台”标签管理当前面板（API Key 或账号登录时）：添加服务器并拷贝安装命令；改名称、地区、分组、标签、隐藏、备注、账单、流量限额；离线通知；拖动排序；删除可撤销；延迟监测任务的增删改；在多台服务器上执行命令看输出；通知设置和测试通知；查看登录设备并让它下线；面板日志
- 深色模式、动态字体、读屏

## 扫码添加面板

仓库里的 `plugin/komari-app` 是一个 Komari 插件（需要 Komari 1.6 以上），每个 Release 里都有打好的 `komari-app-plugin.zip`。

1. 在面板后台的“插件”页面上传这个 zip，启用时同意它申请的权限（注册接口、调用系统接口）。
2. 打开插件的“绑定 App”页面，会显示一个二维码。手机要从别的地址访问面板（比如外网域名）时，先在页面上改好地址。
3. 在 App 的“添加面板”里点“扫码添加”，或者直接用 iPhone 相机扫。

二维码 5 分钟有效、只能用一次。每台手机拿到的是自己专属的面板会话，面板的密码和 API Key 不经过插件，也不在二维码里。在“绑定 App”页面可以看到已绑定的手机并单独解绑。插件的完整流程在 CI 里用真的 Komari 测过一遍（`scripts/plugin_e2e.sh`）。

## 怎么装到手机上

每天晚上（日本时间 21:00）`main` 上有新改动时，GitHub Actions 会在 macOS 上编译并发布一个 **Release**，里面是未签名的 IPA。下载最新的那个，用 AltStore、SideStore、爱思助手等工具自签后安装。

**自动更新**：在 SideStore 或 AltStore 里添加软件源 `https://github.com/awe0io/komari-ios/releases/latest/download/apps.json`，以后每次发版它都会提醒，点一下就更新。App 里“设置 → 检查更新”也会查新版，装了 SideStore / AltStore 的直接交给它安装。

版本号写作“0.1.1（构建 31）”，都是自动的：每次发版最后一位加一，到 9 以后进位到中间一位，中间到 9 再进到第一位（0.1.9 → 0.2.0，0.9.9 → 1.0.0）；构建号是 Actions 的运行序号。

每次运行的 **Artifacts** 里还有：

- `Komari-unsigned-ipa`：同一个 IPA（PR 和手动运行只有这里有）
- `screenshots`：演示数据下各个页面的截图
- `build-logs`：编译日志

有 Mac 的话也可以自己编译：

```sh
brew install xcodegen
xcodegen generate
open Komari.xcodeproj   # 在 Signing & Capabilities 里选自己的 Team，然后运行
```

## 用到的面板接口

首页和详情页用到的（管理功能另走 `POST /api/rpc2` 的 `admin:*` 方法）：

| 用途 | 接口 |
| --- | --- |
| 版本、站点设置 | `GET /api/version`、`GET /api/public` |
| 节点列表 | `POST /api/rpc2` → `common:getNodes` |
| 实时状态（轮询） | `POST /api/rpc2` → `common:getNodesLatestStatus` |
| 当前身份 | `POST /api/rpc2` → `common:getMe` |
| 负载历史 | `GET /api/records/load?uuid=&hours=` |
| 延迟历史 | `GET /api/records/ping?uuid=&hours=` |
| 登录 | `POST /api/login` |

实时数据不走 WebSocket：面板的 WebSocket 会校验 Origin，而且不认 API Key，普通 HTTP 请求两种身份都认。

## 目录

```
App/                    SwiftUI 界面
  Design/               颜色、字号、通用组件
  Model/                面板配置、钥匙串、实时数据、演示数据
  Views/                各个页面
Packages/KomariKit/     面板接口、数据模型、格式化（带单元测试，不依赖界面）
project.yml             XcodeGen 工程描述
scripts/                截图脚本、图标生成脚本（make_icon.py 生成浅色和深色两种图标）
```

界面规范见 [DESIGN.md](DESIGN.md)。

## 许可证

[MIT](LICENSE)。数据来自 [Komari](https://github.com/komari-monitor/komari) 面板的接口，Komari 本身也是 MIT 许可证。
