# TinyCast Capture

为 Tinycast 提供的 macOS 原生截图命令，包含标注、滚动长截图、置顶和百度 Unlimited-OCR。本项目在 Apple Silicon、macOS 27.3 和 Tinycast 0.23.0 上验证。导入后可以在 Tinycast 搜索「截图」，也可以为它设置快捷键。

## 使用

- 拖拽框选，或点击高亮窗口。用选区工具移动和缩放，按 Tab 切换显示器，⌘A 选中当前显示器。
- 选区工具栏提供标注、提取文字、翻译、滚动长截图、置顶、共享和导出。
- 按 ↩、双击选区或单击完成按钮复制图片。⌘S 保存 PNG，⌘Z 撤销，⇧⌘Z 重做，Esc 退出。
- 未框选时，放大镜显示鼠标像素坐标和色值，按 ⌘C 复制色值。
- 长截图开启后，在原窗口里沿同一方向缓慢滚动。右侧预览持续更新，复制或保存拼接结果。
- 首次取屏需在 macOS「隐私与安全性 → 录屏与系统录音」允许 TinyCast Capture。原位翻译使用系统翻译，可能首次要求下载语言包。原位翻译与文字打码需要 OCR 返回位置框。自动打码结果需要人工核对。

## 微信截图功能核对

对标范围为 macOS 微信 4.2.1 的截图流程。功能清单参考电脑版微信的更新说明和「微信派」的公开教程。

| 功能 | 微信 | TinyCast Capture 0.1.0 |
| --- | --- | --- |
| 选区与辅助工具 | 快捷键启动，拖选、尺寸提示、放大取色 | 区域、窗口、当前屏幕，Retina 尺寸和色值，可配置全局快捷键 |
| 标注 | 矩形、椭圆、箭头、画笔、马赛克、文字、表情，以及撤销等编辑操作 | 上述工具，颜色和线宽，撤销及重做。表情使用系统表情 |
| 一键打码 | 自动识别头像、名字、电话号码等，以及手动遮盖 | 手动马赛克，自动遮盖号码、邮箱、带标签的个人信息、人脸和符合聊天布局的候选头像及昵称。复杂头像和昵称仍需人工确认 |
| 图片文字 | 提取、复制、原位翻译 | 百度 Unlimited-OCR 提取文字和位置，系统翻译生成译文，译文可叠加回原位 |
| 长图 | 滚动并拼接为长图 | 手动滚动、实时高度与缩略预览、导出 PNG |
| 完成与输出 | 复制、保存、置顶、微信内分享及直接发送 | 复制、保存、置顶、macOS 共享菜单。微信会话发送可在微信粘贴完成 |
| 微信窗口和账户 | 可通过聊天入口触发并在截屏时隐藏微信，使用收藏表情及联系人 | 独立截图流程，可截取其他应用，由 TinyCast 触发 |

来源为 [微信 Mac 版版本历史](https://apps.apple.com/cn/app/%E5%BE%AE%E4%BF%A1/id836500024?mt=12)、[微信派截图教程转载](https://www.ql1d.com/general/27857563.html)和[截图快捷键与编辑工具资料](https://www.shujuwa.net/weixin/wechat-screenshot-shortcut-keys)。

## 现成方案

| 候选 | 查询结果 |
| --- | --- |
| wxShot | 最接近微信流程的独立 macOS 应用，包含标注、长图、提取和翻译。其公开发行物是独立应用。 [wxShot 项目](https://github.com/ntfstool/wxShot) |
| Screenshot | Raycast 扩展，通过 macOS 系统工具截取。公开的命令覆盖区域、窗口和系统标注入口。 [Screenshot 扩展](https://www.raycast.com/Aayush9029/screenshot) |
| CleanShot X 扩展 | 提供截图、长图、OCR 与置顶入口，依赖另装 CleanShot X。 [CleanShot X 扩展](https://www.raycast.com/Aayush9029/cleanshotx) |
| Shotori | Rust 截图应用，覆盖标注、OCR、置顶和长图，macOS 发行为测试构建。 [Shotori 项目](https://github.com/shotori-screenshot/shotori) |

此次检索未找到同时满足微信截图工作流、TinyCast 本地导入和独立 Rust 实现的成熟插件。本机接入使用 [TinyCast 自定义命令](https://tinycast.dev/docs/launcher/commands/)。

## 构建和导入

需要 Apple Silicon、macOS 26 或更高版本、Xcode 命令行工具、Rust 1.93 或更高版本，以及用于安装 OCR 的 `uv`。

```bash
cargo test
cargo clippy --all-targets -- -D warnings
./packaging/build.sh
./packaging/install.sh
./ocr/install.sh
```

构建产物在 `dist/TinyCast Capture.app`。安装脚本把应用放到 `~/Applications`，把命令脚本放到 `~/Library/Application Support/TinyCast Capture/Commands`。新机器可以在 TinyCast 的「设置 → 命令」启用自定义命令并选择「导入 Raycast 脚本」，导入该目录，再按需要为「截图」设置快捷键，例如 ⌥E。导入后可在命令编辑器中选择取景框图标。截图应用的 macOS 图标随构建产物安装。

```bash
"dist/TinyCast Capture.app/Contents/MacOS/TinyCastCapture" --self-test
"dist/TinyCast Capture.app/Contents/MacOS/TinyCastCapture" --translation-self-test
```

## 本地 OCR

文字提取、原位翻译的文字识别和自动打码的文字识别都调用百度 Unlimited-OCR。使用 [Baidu 原始模型](https://github.com/baidu/Unlimited-OCR)的 [MLX 4-bit 转换版](https://huggingface.co/mlx-community/Unlimited-OCR-4bit)，模型权重约 2.45 GB，独立安装到用户的应用支持目录。安装脚本固定 MLX 依赖与模型修订版本，并校验权重的 SHA-256。OCR 进程只在识别时启动，通过标准输入接收截图，在离线环境中推理，完成后退出。Vision 用于检测打码候选头像和人脸。

在本机安装模型后，可以用一张本地测试图片验证整个识别路径。

```bash
python3 -m unittest discover -s ocr -v
"dist/TinyCast Capture.app/Contents/MacOS/TinyCastCapture" --ocr-self-test /绝对路径/测试图.png
```

## 实现与许可证

编辑状态、撤销历史、自动遮盖规则和长截图拼接使用 Rust。Swift 接入原生窗口、ScreenCaptureKit、系统翻译和图片导出。普通截图保留系统图像及矢量笔迹，长图的像素输出上限为 96 MiB 或 24,000 px，先到者为准。关闭截图和所有置顶窗口后，截图进程退出。

项目采用 [GPL-3.0-only](LICENSE)。Baidu 模型及其 MLX 转换权重采用各自发布页注明的 MIT 许可证，权重由安装脚本单独获取。
