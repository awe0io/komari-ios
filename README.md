# Komari for iOS

[Komari](https://github.com/komari-monitor/komari) 服务器监控的原生 iOS 客户端，SwiftUI 编写，支持 iOS 17 及以上。

## 功能

- 添加多个 Komari 面板，在标题上点一下切换
- 服务器列表：在线状态、CPU / 内存 / 硬盘用量、实时网速，离线的沉到最后
- 服务器详情：实时数据、流量限额、负载历史图表（CPU、内存、硬盘、网络、负载、连接数）、三网延迟和丢包、系统信息、账单到期
- 三种登录方式：游客、API Key、账号密码（支持两步验证，会话过期自动重新登录）
- 底栏“后台”标签管理当前面板（API Key 或账号登录时）：添加服务器并拷贝安装命令；改名称、地区、分组、标签、隐藏、备注、账单、流量限额；离线通知；拖动排序；删除可撤销；延迟监测任务的增删改；在多台服务器上执行命令看输出；通知设置和测试通知；查看登录设备并让它下线；面板日志
- 深色模式、动态字体、读屏

## 怎么装到手机上

每次推送到 `main`，GitHub Actions 会在 macOS 上测试、编译，并发布一个 **Release**，里面是未签名的 IPA。下载最新的那个，用 AltStore、SideStore、爱思助手等工具自签后安装。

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

全部是只读的：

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
