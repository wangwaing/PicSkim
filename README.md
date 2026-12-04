# 影见 PicSkim

影见是一款中文桌面看图软件，支持缩略图、单张和连续浏览。Mac 版适用于 Apple 芯片（M 系列），可通过 Finder 打开常用图片，并在设置中更改默认应用。首个 v0.1.0 预发布包使用开发暂名「轻览 / LightView」。

[Mac 下载](https://github.com/wangwaing/PicSkim/releases) · [更新日志](CHANGELOG.md)

## 使用

下载 Mac 精简安装镜像后，双击镜像，把 PicSkim 拖到「应用程序」或直接打开。系统要求以发行说明为准。启动后点「打开图片」或「打开文件夹」，也可拖入一个文件或文件夹。

- Mac 看图窗口、图片信息卡片和设置采用系统 Liquid Glass，随 macOS 自动切换浅色和深色外观。
- Mac 应用图标的浅色版是橙色太阳，深色版是香槟金月牙。在 macOS「系统设置 → 外观 → 图标与小组件样式」中选择「深色」，再选「自动」，Finder 和 Dock 会随系统切换。
- 打开文件夹先进入缩略图，双击图片进入单张。
- Mac 版在「查看 → 浏览模式」切换缩略图、单张和连续浏览。缩放、旋转和全屏也在「查看」菜单。Windows 工程仍使用工具栏。
- 左／右方向键切图；Command 加减缩放（Windows 为 Ctrl），Command-0 适配，Command-1 原始尺寸。
- Mac 版双击空白看图区打开选图对话框。单张看图时，左键拖动可移动窗口，放大后用 ⌘＋左键拖动可平移图片。
- Mac 版单张看图时，上滚放大、下滚缩小。窗口底部显示缩放比例，每隔 10 个百分点短暂吸附并放大数字。继续滚动可越过刻度。
- 按住图片约半秒可查看玻璃信息卡片，其中包含缩略图、分层路径和文件信息。读到拍摄参数时分行显示，有 GPS 时由 Apple 地图显示拍摄位置，底图需要联网。长按期间可用滚轮翻看内容，松开即隐藏。
- Mac 版点击关闭按钮、双击图片或在看图区按中键，都会关闭图片和窗口。
- Command-R 旋转显示；Command-Shift-F 全屏，Esc 先退出全屏，再回到缩略图。
- 文件菜单中可在文件夹里定位图片。
- Mac 版可从 Finder 把图片拖到空白区、单张、缩略图或连续浏览区。也可将图片拖到 Dock 上的影见图标。
- Mac 看图窗口居中并按图定尺寸。原尺寸超出屏幕可用区域时，图片与普通窗口都按比例缩小，显示整张图片。
- Mac 标题栏和状态栏在鼠标靠近上缘和下缘时分别显示。点击状态栏右侧文件夹名称可在 Finder 打开。鼠标靠近左右缘可点箭头切图，右上角图钉可开启或取消置顶。

Mac 版单张看图会自动播放动态 GIF。扫描文件夹仅处理当前层，旋转只影响显示。连续模式使用最长边 1600 像素预览，单张模式读取原图，解码内存预算为 256 MB，过大或损坏的图片可能显示读取失败。图片缓存仅存于内存。PSD、RAW、压缩包仍待专项支持。

## Finder 打开方式

将 PicSkim 放入「应用程序」后，可以在常见图片上右键选择「打开方式」→「PicSkim」，也可以从应用内打开。Mac 版支持 JPEG、PNG、GIF、BMP、TIFF、WebP、HEIC／HEIF、AVIF、ICO 和 SVG。

使用 Command-, 打开「设置」，再进入「文件关联」。「关联常用图片类型」默认开启，负责主动登记候选。关闭后停止主动登记，现有候选和默认应用由 macOS 管理。点击「设为默认看图应用…」才会发起更改，macOS 可能逐项询问是否允许。设置页会显示系统当前使用影见作为默认应用的类型数量。

## 关闭窗口与退出

Mac 版关闭最后一个看图窗口后，影见默认继续运行。再次点击 Dock 图标时直接打开选图对话框。取消时留在 Dock。关闭「设置 → 通用 → 关闭窗口后在 Dock 保持运行」可改为关完窗口就退出。无论开关状态，按 Command-Q 均可退出。

## 检查和安装更新

在设置最后的「关于」页可以查看版本和打开 GitHub。「更新」页和「帮助」菜单可以手动检查。Mac 版默认定期检查，并自动下载经签名验证的更新，在退出时安装。关闭自动安装后，发现新版仍会提醒，可以自己决定是否下载安装。更新偏好会保留。

请先把 PicSkim 拖到「应用程序」再使用更新功能。从镜像运行、应用所在位置不可写、网络失败或更新校验失败时，可使用 GitHub Releases 手动下载。从 0.2.0 或更早版本升级时，先手动安装支持更新的 0.3.0。

## 构建和打包（供后续助手维护）

依赖 C++17、CMake 3.24+ 和 Qt Widgets / Concurrent / Svg / Test。Mac 构建至少需要 Qt 6.9，Windows 构建至少需要 Qt 6.5。Mac 发行包的实际 Qt 版本和最低系统以验证记录为准。

Mac：运行 `scripts/build-mac.sh`；打包运行 `scripts/package-mac.sh`。只安装 `cmake qtbase qtimageformats qtsvg` 即可，不需完整 Qt 套件。`QT_PREFIX` 可指定其他 Qt 安装。精简镜像使用官方 Qt macOS 6.12.1 SDK（包含 Qt Base、Qt SVG、Qt Image Formats）。将 `QT_PREFIX` 指向该 SDK 后运行 `scripts/package-mac.sh --compact`，构建输出默认位于 `build-compact/`，镜像采用 LZMA 压缩并放在 `开发版/`。在本地项目工作区使用时，镜像仍放在与 `应用/` 同级的 `开发版/`。

Windows：安装含相应编译器套件的 Qt，CMake 指定其路径后构建 `PicSkim`，发布需使用 `windeployqt` 带上依赖。该路径尚待实际验证。

每次发布先递增 `VERSION` 和 Mac 内部构建号，并追加更新日志。同一次发行的程序、镜像和 GitHub 标签使用相同的版本号。0.x 阶段按 0.2.0、0.3.0、0.4.0 依次发布。

Mac 构建还需要 [Sparkle 2.10.1 官方 SDK](https://github.com/sparkle-project/Sparkle/releases/tag/2.10.1)。将 `SPARKLE_ROOT` 指向解压后包含 `Sparkle.framework` 的目录。更新签名和发布流程见 [Mac 更新发行流程](macos/UPDATES.md)。

使用动态链接 Qt，未复制 qView、nomacs 或原版应用源码和图标。Qt 与随附组件的许可证随开发包保留，正式分发前仍需完成相应许可资料、签名和发布准备。

Mac 图标源文件为 `macos/PicSkim.icon`。只改程序时，CMake 使用 `macos/icon-resources/` 下已有的图标资源。编辑图标后，用完整 Xcode 27.2 的工具链运行 `scripts/compile-mac-icon.sh <输出目录>`，将生成的 `Assets.car` 与 `PicSkim.icns` 更新到该目录。
