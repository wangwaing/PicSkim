# Mac 更新发行流程

Mac 版以 Sparkle 2.10.1 读取 GitHub 仓库根目录 `appcast.xml`。当前发布通道为 GitHub 上的 Mac 预览版。Sparkle 比较递增的 Mac 内部构建号，自动应用目标系统要求。它先验证带签名的更新清单，并在解包前验证镜像签名。日常检查由 Sparkle 调度。自动安装默认开启，用户可以关闭，设置通过 Sparkle 保留。

发布时从 `VERSION` 读取应用版本并递增内部构建号。使用 macOS SDK 和 Sparkle SDK 构建原生精简 DMG。将已测试的同一份镜像上传到 GitHub 预发布，并核对远端校验值。随后更新 `appcast.xml`，加入同一版本的 GitHub 下载 URL、显示版本号、内部构建号和最低 macOS。旧条目可保留供对应系统使用。

更新镜像和更新清单都必须使用同一把 PicSkim 更新密钥签名。公钥在 `update-public-key.txt`。私钥只保存在发行 Mac 的登录钥匙串中，使用独立账号名 `PicSkim`，严禁提交到仓库。不要在发版时重新生成密钥。运行 `scripts/make-appcast.py --help` 查看参数。工具会只读挂载 DMG，并在签名前核对内部应用的版本号、构建号、最低 macOS 和应用标识。清单签名完成后，发布时应逐字节保留文件。签名格式与示例见 [Sparkle 发布文档](https://sparkle-project.org/documentation/publishing/)。

优先发布并核对 GitHub 镜像，再向 `main` 同步已签名清单，避免客户端看到尚不可下载的更新。保留 Apple 签名和公证的独立状态说明。Sparkle 更新签名用于验证此项目发布的下载内容。
