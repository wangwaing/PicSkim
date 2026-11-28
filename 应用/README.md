# 影见 PicSkim · 0.1.0 开发版

独立编写的桌面看图程序，提供中文界面。Mac 仅生成 arm64，Windows 共用 C++ / Qt 工程，目前已在 Mac 验证。

## 使用

安装镜像位于项目根目录「开发版」。双击影见安装镜像，把 PicSkim 拖到「应用程序」或直接打开。用「轻览 / LightView」发布的首个 v0.1.0 预发布包也可以按相同步骤打开。当前开发包以 macOS 27.2.1 构建，程序构建最低系统为 27.2，正式兼容范围后续另定。启动后点「打开图片」或「打开文件夹」，也可拖入一个文件或文件夹。

- 打开文件夹先进入缩略图，双击图片进入单张。
- 工具栏切换缩略图、单张和连续浏览。
- 左／右方向键切图；Command 加减缩放（Windows 为 Ctrl），Command-0 适配，Command-1 原始尺寸。
- 双击图片在适配与原始尺寸之间切换；放大后拖动平移，普通滚轮滚动，Command 加滚轮缩放。
- Command-R 旋转显示；Command-Shift-F 全屏，Esc 先退出全屏，再回到缩略图。
- 文件菜单中可在文件夹里定位图片。

不递归扫描子目录；不修改原图。当前 GIF 仅显示静态帧；PSD、RAW、HEIC、压缩包未专项支持。连续模式使用最长边 1600 像素预览，单张模式读取原图，解码内存预算为 256 MB，过大或损坏的图片可能显示读取失败。图片缓存仅在内存，不写磁盘；窗口位置保存在系统设置中。开发版还需大图库和各类长图的体验验证。

## 构建和打包（供后续助手维护）

依赖 C++17、CMake 3.24+、Qt 6.5+ Widgets / Concurrent / Test。Mac 的实际 Qt 版本和最低系统以验证记录为准。

Mac：运行 `scripts/build-mac.sh`；打包运行 `scripts/package-mac.sh`。只安装 `cmake qtbase qtimageformats qtsvg` 即可，不需完整 Qt 套件。`QT_PREFIX` 可指定其他 Qt 安装。精简镜像使用官方 Qt macOS 6.12.1 SDK（包含 Qt Base、Qt SVG、Qt Image Formats）。将 `QT_PREFIX` 指向该 SDK 后运行 `scripts/package-mac.sh --compact`，构建输出默认位于 `build-compact/`，镜像采用 LZMA 压缩。

Windows：安装含相应编译器套件的 Qt，CMake 指定其路径后构建 `PicSkim`，发布需使用 `windeployqt` 带上依赖。该路径尚待实际验证。

使用动态链接 Qt，未复制 qView、nomacs 或原版应用源码和图标。Qt 与随附组件的许可证随开发包保留，正式分发前仍需完成相应许可资料、签名和发布准备。
