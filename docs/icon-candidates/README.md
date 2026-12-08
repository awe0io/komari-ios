# 图标候选

只用来挑图标，不合入 main。选定后由 `scripts/make_icon.py` 生成正式图标。

## 第七轮：纯白底，黑色主体，一处蓝色点睛

构图左右对称，黑色主体，只有一处蓝色的光。三行分别是浅色、深色、主屏幕上的实际大小（深色外观下背景变深，灯塔和方碑换成浅色）。

![第七轮](round7/preview.png)

| 编号 | 名字 | 想法 | SVG |
| --- | --- | --- | --- |
| 24 | 日食 | 黑色圆盘外一圈蓝光，正上方一颗光点。再暗的时候，也有一圈光替你亮着。 | [浅色](round7/24-eclipse.svg) · [深色](round7/24-eclipse-dark.svg) |
| 25 | 日出 | 蓝色的光从黑色圆盘背后露出一弯，顶上一颗光点：天亮了，服务器还在。 | [浅色](round7/25-sunrise.svg) · [深色](round7/25-sunrise-dark.svg) |
| 26 | 灯塔 | 黑色的塔，顶上亮着一盏蓝灯，整夜替你守着。 | [浅色](round7/26-lighthouse.svg) · [深色](round7/26-lighthouse-dark.svg) |
| 27 | 方碑 | 一块黑色方碑，上面一道蓝光，亮着就是在线。 | [浅色](round7/27-monolith.svg) · [深色](round7/27-monolith-dark.svg) |

[四个并排的 SVG](round7/preview.svg)。本地生成：`python3 tools/designs7.py /tmp/out`，对比图：`python3 tools/board.py designs7 /tmp/out`。

## 第六轮：推翻重来

全新的四个构思，前几轮的东西一个都没用。三行分别是浅色、深色、主屏幕上的实际大小。

![第六轮](round6/preview.png)

| 编号 | 名字 | 想法 | SVG |
| --- | --- | --- | --- |
| 20 | 日食 | 一轮黑色的月亮挡住了光，边上还是亮着一圈，右上角一颗光点。再暗的时候，也有一圈光替你亮着。 | [浅色](round6/20-eclipse.svg) · [深色](round6/20-eclipse-dark.svg) |
| 21 | 方碑 | 把一台服务器抽象成一块黑色的方碑，上面一道绿光：亮着就是在线。 | [浅色](round6/21-monolith.svg) · [深色](round6/21-monolith-dark.svg) |
| 22 | 开关 | 一个打开的开关。服务器开着，它就是绿的。 | [浅色](round6/22-toggle.svg) · [深色](round6/22-toggle-dark.svg) |
| 23 | 灯笼 | 夜里提一盏灯守着，灯亮着就是还在线。 | [浅色](round6/23-lantern.svg) · [深色](round6/23-lantern-dark.svg) |

[四个并排的 SVG](round6/preview.svg)。本地生成：`python3 tools/designs6.py /tmp/out`，对比图：`python3 tools/board.py designs6 /tmp/out`。

## 第五轮：简单、克制

每个只有一个主体、最多两种颜色，靠细腻的渐变出体积。三行分别是浅色、深色、主屏幕上的实际大小。

![第五轮](round5/preview.png)

| 编号 | 名字 | 想法 | SVG |
| --- | --- | --- | --- |
| 16 | 在线环 | 一圈快要合上的环，一颗发光的小球（Komari，小毬）沿着环往前走：在线时长一点点攒满。 | [浅色](round5/16-uptime.svg) · [深色](round5/16-uptime-dark.svg) |
| 17 | 陀螺 | Komari 念起来是 koma（陀螺）加 mari（毬）。陀螺一直转就不会倒，服务器也一样。 | [浅色](round5/17-koma.svg) · [深色](round5/17-koma-dark.svg) |
| 18 | 风筝 | 风筝在天上就是“在线”，线一直连在你手里。 | [浅色](round5/18-kite.svg) · [深色](round5/18-kite-dark.svg) |
| 19 | 小毬 | 一颗悬着的绿色小球，就是名字本身，也是“在线”的那盏绿灯。 | [浅色](round5/19-mari.svg) · [深色](round5/19-mari-dark.svg) |

[四个并排的 SVG](round5/round5-preview.svg)。本地生成：`python3 tools/designs5.py /tmp/out`（纯 Python 标准库）。

## 第三轮：分层矢量 + 系统液态玻璃

这一轮每个图标都是几块简单的大形状，分前后几层，做成 Icon Composer 的 `.icon`，玻璃质感、深色和着色模式由系统渲染（下图是 Xcode 自带的 `ictool` 在云端渲染的真实效果；三行分别是浅色、深色、着色，最下面是主屏幕上的实际大小）。

![第三轮](round3-render/preview.png)

| 编号 | 名字 | 想法 | SVG |
| --- | --- | --- | --- |
| 11 | 陀螺 | Komari 念起来正好是 koma（日语的陀螺“独楽”）加 mari（毬）。陀螺只要一直转就不会倒，服务器也一样；顶面一圈圈的色环像水波，也像一次次心跳上报。 | [浅色](svg/11-koma.svg) · [深色](svg/11-koma-dark.svg) |
| 12 | 牛顿摆 | 一头的球撞过去，另一头马上弹起来，就像 ping 一下、服务器回一声。绿色那颗是在线的服务器。 | [浅色](svg/12-cradle.svg) · [深色](svg/12-cradle-dark.svg) |
| 13 | 纸鹤 | 每台服务器上的 agent 像一只纸鹤，定时把消息送回面板。 | [浅色](svg/13-crane.svg) · [深色](svg/13-crane-dark.svg) |
| 14 | 风筝 | 风筝在天上就是“在线”。线一直连在你手里，飘带上的结是一台台服务器。 | [浅色](svg/14-kite.svg) · [深色](svg/14-kite-dark.svg) |
| 15 | 浮标 | 钓鱼时盯着浮标，平时一动不动，有动静马上就知道。顶上的绿灯亮着，就是一切正常。 | [浅色](svg/15-bobber.svg) · [深色](svg/15-bobber-dark.svg) |

[五个并排的 SVG 总览](svg/round3-preview.svg)。单个 SVG 是不带玻璃效果的平面版，`round3/` 里是给 Xcode 用的 `.icon` 包。

重新生成：`python3 tools/designs3.py /tmp/out`（纯 Python 标准库），推到这个分支后 `Icons` 工作流会渲染玻璃效果。

## 第二轮：更独特的构思

![第二轮](round2/preview.png)

| 编号 | 名字 | 想法 |
| --- | --- | --- |
| 6 | 小毬 | Komari 读起来像日语的“小毬”（小手鞠球）。靛蓝底线的手鞠球，顶上是菊花纹，花纹汇聚的极点是一颗绿珠子，就是在线指示灯。 |
| 7 | 机箱猫 | 一台长了猫耳朵的服务器：眼睛是两颗绿色指示灯，胡须是散热孔。 |
| 8 | 指示灯 | 拉丝金属面板上一颗亮着的绿色指示灯。一切正常，它就一直亮着。 |
| 9 | 萤火虫 | 夜里一只萤火虫，飞过的轨迹是一段心跳。亮着就说明还在线。 |
| 10 | 石堆 | 几块石头叠得稳稳的，最上面一块亮着绿光。服务器要的就是一个“稳”字。 |

## 第一轮

![第一轮](preview.png)

1 机架、2 仪表盘、3 深色折线、4 K 字标、5 状态格。

## 重新生成

纯 Python 标准库，不需要装任何东西：

```sh
python3 tools/candidates2.py /tmp/out 6 7      # 只画 6 号和 7 号
python3 tools/preview.py /tmp/out/preview.png /tmp/out/icon-6.png /tmp/out/icon-7.png
```
