# 启动台 · LaunchpadReplica

[下载版本](https://github.com/lilei9370-glitch/LaunchpadReplica/releases) · [安装与权限](docs/INSTALL.zh-CN.md) · [完整操作手册](docs/MANUAL.zh-CN.md) · [5K 内存实测](docs/PERFORMANCE.zh-CN.md) · [发布与验证](docs/RELEASE.zh-CN.md) · [English](README.en.md)

升级到 macOS 27.3 后，我想念以前那个能翻页、能拖图标建文件夹的启动台，也不想为了偶尔找一个 App，全天多挂一个进程。于是做了这个：全屏灰色毛玻璃、7 × 5 图标网格，用的时候点开，选好应用就退出。它是一款独立的原生 Mac App，不是替换苹果系统组件的补丁。

**5K 全屏，稳定物理占用 34.46 MB，稳定 RSS 103.65 MB。** 这是 M4 MacBook Air 上 build 13 展开时的同一组读数，不是“整套软件只用 34 MB”的承诺。对照同机 QLaunch 低内存模式分别为 207.23 MB 和 176.47 MB；两款软件的背景、图标大小和应用来源不同。[查看峰值、条件和测量方法](docs/PERFORMANCE.zh-CN.md)。默认关窗后进程退出，不占常驻内存。

**v0.1.0 未 Apple 公证预览：** 公开下载文件为 `LaunchpadReplica-0.1.0-macos-arm64.zip`（Apple 芯片、macOS 27.3，ZIP 内为 `Launchpad Replica.app`）。它只有临时签名，不等于 Apple 公证；请核对同发行页的 SHA-256。

## 5K 实机截图（2×）

截图来自实际运行的启动台，使用 macOS 自带应用演示，不包含个人布局。

![启动台首页：灰色毛玻璃背景和应用图标网格](docs/screenshots/grid.png)

![文件夹展开：圆角面板内展示系统应用图标](docs/screenshots/folder.png)

## 上手一分钟

1. 从上方“下载版本”获取发布包，解压后把 App 放进“应用程序”。不改包内文件；先校验 ZIP 的 SHA-256 和解压后 App 的代码签名完整性。公开预览未经过 Apple 公证；首次打开若被拦截，或想直接从特定版本的源码在自己 Mac 上编译，请读[安装与权限](docs/INSTALL.zh-CN.md)。不需要关闭整机安全保护。
2. **搜或翻：** 键入应用名称、拼音或首字母；普通滚轮翻页，也可用 **← / →**（搜索框为空时），或在空白处按住鼠标左键横拖。单击图标启动应用。
3. **排一排：** 拖到图标的**侧边**是换位，拖到**正中**停约半秒、看到圆角框再松手，是建文件夹或加入已有文件夹。在文件夹里，按住 App 拖出圆角框，就能继续把它放到主网格。
4. **调疏密：** **Control + 滚轮**联动调整网格间距和图标大小。右键图标可隐藏，右键空白处可恢复。
5. **退出：** 单击最外圈空白，或双击图标间空位。文件夹里点框外只返回主网格，不会关掉启动台。

可选收录自己 SSD 上的应用、导入旧启动台布局，或设置 F4 唤起。外置目录由你指定，应用搜索和启动都在本机完成，不需要账号。详见[完整操作手册](docs/MANUAL.zh-CN.md)。

已测开发机：Apple M4、16 GB、macOS 27.3、5K Retina 屏。其他机型和系统的支持范围以对应 Release 为准。本项目与 Apple 无隶属关系。
