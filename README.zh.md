<div align="center">
<img src="docs/icon.png" width="128" alt="">

# ScreenOCD

**几台屏，看着像一台。**

[English](README.md) · 中文

<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/panel-zh-dark.png">
<img src="docs/panel-zh-light.png" width="364" alt="面板：两台屏按真实比例画出来，一条线从中间穿过；下面是亮度和音量滑条，还有同高过屏、一起明暗、亮度键三个开关">
</picture>
</div>

桌上两台屏，鼠标从这边过去，落点低了两厘米。一台亮一点，一台黄一点，同一个窗口拖过去大了四分之一。ScreenOCD 是一个菜单栏小工具，用眼睛对一次，以后就都齐了。

## 能做什么

- **同高过屏**：相邻两台屏各有一条线，靠上、靠下各对平一次。之后鼠标不管从哪个高度过去，落点都一样高，跟尺寸和分辨率无关。一台比另一台高出来的那截，鼠标会去最近的位置，不会撞墙。拖着窗口过去也一样。
- **亮度和白色对齐**：两台屏放同一块灰，用方向键调亮暗和冷暖，调到看起来一样。
- **一起明暗**：苹果屏变亮变暗，其他屏按你对好的样子跟着变。
- **声音一样响**：两边喇叭轮流放同一段轻轻的沙沙声，调到听着一样响。
- **字和窗口一样大**：告诉你两台屏上的东西大小差多少，哪几档分辨率最接近。你选了才改，不确认就自动改回去。
- **亮度和音量**：每台屏都在一个面板里；给 HDR 留了余量的苹果屏还能再亮一截。
- **亮度键**（默认关）：键盘上的亮度键、音量键也能管外接屏。

每套屏各记各的：家里、公司、只有笔记本。App 有中文和英文，跟着系统语言走。

## 不做什么

没有账号，不联网，不做统计。你不开，它就不会登录时自动打开。亮度、白色和音量会停在你调好的样子。除此之外，它只在你要求时往系统里存两样：对线之后，把屏幕存到对平的位置，等于你自己在系统设置里拖过去；「一样大」会存下你确认过的分辨率。

## 安装

需要 macOS 14 或更新。要调非苹果屏的亮度、白色、音量，需要苹果芯片，而且连接要能传 DDC/CI；有些扩展坞、转接头和电视传不了。

从 Releases 下载 zip，把 ScreenOCD 放进「应用程序」。它没有经过苹果公证，第一次会被拦下：先打开一次，再去「系统设置 › 隐私与安全性」点**仍要打开**。

也可以自己编译：

```sh
scripts/build-app.sh        # 生成 build/ScreenOCD.app
```

## 权限

过屏、亮度、声音、大小都不用任何权限。只有**亮度键**要一个，因为 macOS 不许程序随便看按键：在面板里点「去系统设置里允许…」。给了权限，macOS 会把每次按键都给它看；它只处理亮度键、音量键和静音键，其余原样放行，什么都不存。更新之后，系统可能要你重新给一次：从列表里删掉 ScreenOCD 再加回来。

## 要知道的

- 运行时，系统设置里会看到几台屏只碰着一个角。这是故意的：不这样，macOS 会把箭头的一部分按它自己的高度画到另一台屏上。退出后就恢复。
- 如果同时在用 [Crisp](https://github.com/didriksg/Crisp)，两边的过屏开关只留一个：它的「跨越不齐的边缘」，或者这里的「同高过屏」。
- 把一台屏搬到了另一边？先关掉「同高过屏」，在「系统设置 › 显示器」里把它拖过去，再重新对齐。
- 额外亮度不影响截图。
- 在 macOS 27、两台屏上开发。三台以上有自动测试，还没在真桌子上试过，欢迎反馈。

## 原理

两组对平的线就够算出两条屏边之间的直线换算，不用知道毫米数；屏幕自己报的尺寸常常不准。核心部分（`Sources/ScreenOCDCore`）不依赖 AppKit，有测试：`swift test`。`scripts/pictures.sh zh-Hans docs` 用编的屏画出面板。

## 致谢

- [Crisp](https://github.com/didriksg/Crisp)（MIT）：面板的样子、按键、每按一下调多少、额外亮度
- [Strait](https://github.com/seiry/strait)（MIT）：按真实高度过屏
- [MonitorControl](https://github.com/MonitorControl/MonitorControl)、[m1ddc](https://github.com/waydabber/m1ddc)（MIT）：和显示器通信
- [BrightIntosh](https://github.com/niklasr22/BrightIntosh) 证明了额外亮度做得到，[LittleBigMouse](https://github.com/mgth/LittleBigMouse) 在 Windows 上做过屏（两个都没有用它们的代码）

## 关于名字

说的是我们自己和自己的屏幕，不是拿病开玩笑。强迫症远不只是喜欢横平竖直；需要了解或帮助，可以看[国际强迫症基金会](https://iocdf.org)。

## 支持一下

ScreenOCD 免费，功能都不锁。要是它让你的桌面顺眼了，可以[请我喝杯咖啡](https://github.com/sponsors/hanknano)。

## 许可证

[MIT](LICENSE)，[引用的第三方代码](THIRD_PARTY_NOTICES.md)
