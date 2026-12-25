# TinyCast Capture

面向 **Tinycast 正式版**的 macOS 截图工具。支持框选、窗口捕捉、标注、滚动长图、截图置顶和本地百度 Unlimited-OCR。适用于 Apple Silicon 和 macOS 26 或以上版本。

## 安装和导入

需要 Xcode 27、Rust 1.93 或更新版本。OCR 安装需要 `uv`。

```bash
./packaging/build.sh
./packaging/install.sh
./ocr/install.sh
```

应用安装到 `/Applications/TinyCast Capture.app`。首次截图时，在 macOS「系统设置 → 隐私与安全性 → 录屏与系统录音」允许 **TinyCast Capture**。使用本地或 Developer ID 签名时，可以在构建前设置 `CAPTURE_SIGNING_IDENTITY`。临时签名的构建更新后，macOS 可能要求重新授权。

1. 打开 Tinycast 正式版的「设置 → 命令」，启用「自定义命令」。
2. 选择「导入 Raycast 脚本」，选取安装器输出的 `~/Library/Application Support/TinyCast Capture/Commands`。该目录中的脚本会注册「截图」和「截图设置」。
3. 给「截图」设置全局快捷键，例如 **⌥E**。在 Tinycast 中运行「截图设置」可以调整默认显示器、回车或双击后的动作、取色放大镜。

已安装 0.1 的用户可保留现有「截图」命令和快捷键。0.2 安装器保留命令脚本的路径，把应用迁到 `/Applications`，旧的用户目录版本会移动到应用支持目录里的迁移备份。构建目录也包含可选的 [导入脚本源文件](packaging/Commands)。

Tinycast 正式版 0.23.0 支持导入自定义脚本命令。本项目采用该入口和原生设置窗口。原生 `.tcext` 的本地装载属于 Tinycast Dev 的开发者模式。 [Tinycast 命令文档](https://tinycast.dev/docs/launcher/commands/) · [Tinycast 0.23.0 发布说明](https://github.com/abue-ammar/tinycast/releases/tag/v0.23.0) · [开发者扩展说明](https://github.com/abue-ammar/tinycast/blob/v0.23.0/docs/development.md#developer-mode-for-extensions)

## 使用

- 拖拽框选或点击高亮窗口，按 Tab 切换显示器，按 ⌘A 选中当前显示器。
- 选区工具栏支持矩形、椭圆、箭头、画笔、马赛克、文字和系统表情。⌘Z 撤销，⇧⌘Z 重做。
- 默认按回车或双击选区复制。⌘C 复制图片，⌘S 存储 PNG，Esc 退出。
- 未框选时，放大镜显示鼠标像素坐标和色值，⌘C 复制色值。也可在截图设置关闭放大镜。
- 长截图开启后，在原窗口里沿同一方向缓慢滚动。预览会更新拼接高度，结果可以复制或存储。
- OCR、原位翻译和自动打码需要安装模型。系统翻译可能另需下载语言包。自动打码支持号码、邮箱、带标签的个人信息及候选人脸、头像和昵称，请核对结果后再分享。

功能对标资料包括 [微信 Mac 版更新记录](https://apps.apple.com/cn/app/%E5%BE%AE%E4%BF%A1/id836500024?mt=12)和[微信截图操作教程](https://www.ql1d.com/general/27857563.html)。微信收藏表情和聊天内直接发送依赖微信账户，截图可通过系统共享或剪贴板发送。

## 实现和资源使用

- `crates/capture-core` 包含安全 Rust 的编辑状态、撤销和重做、打码规则和长图拼接。 `crates/capture-ffi` 管理 Swift 与 Rust 的数据借用和释放。
- `native` 使用 Swift 6 严格并发检查。截图文档拥有编辑状态和冻结画面，长图会话拥有滚动监听、抓帧任务和拼接 actor。Swift 端直接借用 ScreenCaptureKit 的 BGRA 像素缓冲区，Rust 只复制长图新增的行，保留最多 96 MiB 或 24,000 px。PNG 存储由 ImageIO 写入临时文件后原子替换目标。
- `ocr` 固定 [百度 Unlimited-OCR](https://github.com/baidu/Unlimited-OCR) 的 [MLX 4-bit 权重](https://huggingface.co/mlx-community/Unlimited-OCR-4bit)及 Python 依赖，并验证权重 SHA-256。权重约 2.45 GB。独立进程通过本地管道接收图片，只在 OCR 请求时运行，处理结束或取消后退出。截图和所有置顶窗口关闭后，截图应用也会退出。
- 图标同时提供现代 Asset Catalog 和 ICNS，应用使用系统级安装路径。系统权限清单与 Finder 都能解析应用图标。

取屏及内存取舍参考 [Apple ScreenCaptureKit 单帧截图](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager)和 [SCStream 帧队列说明](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/queuedepth)。Rust 编辑与平台捕获的边界参考 [Shotori](https://github.com/shotori-screenshot/shotori)，原生编辑和滚动捕获交互参考 [Stillframe](https://github.com/kartikjain-dev/stillframe)。

## 验证

```bash
cargo fmt --all --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
python3 -m unittest discover -s ocr -v
./packaging/build.sh
"dist/TinyCast Capture.app/Contents/MacOS/TinyCastCapture" --self-test
"dist/TinyCast Capture.app/Contents/MacOS/TinyCastCapture" --translation-self-test
"dist/TinyCast Capture.app/Contents/MacOS/TinyCastCapture" --ocr-self-test /绝对路径/测试图.png
```

项目采用 [GPL-3.0-only](LICENSE)。百度模型和其 MLX 转换权重按上游发布页所列的 MIT 许可使用，由安装脚本单独下载。
