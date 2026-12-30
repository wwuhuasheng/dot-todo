# 使用与开发

## 配置云端 AI（0.9.0 起）

1. 点击菜单栏的勾号 →「AI 识别设置」。也可以在浮窗的「…」里打开设置。
2. 0.9.1 默认使用 DeepSeek。保留预填的 `https://api.deepseek.com/chat/completions` 和 `deepseek-flash`，点击[获取 DeepSeek API Key](https://platform.deepseek.com/api_keys)，将密钥粘贴到应用里。
3. 填入模型 ID 和 API Key。截图需要支持 `image_url` 和 Base64 图片输入的视觉模型。纯文本模型可以处理手动提交或拖入的文字。接口不接受 `response_format` 时关闭「请求 JSON 模式」，模型仍需按提示输出 JSON。
4. 「测试连接」发送模拟开会文字，「测试图片」发送同一条消息生成的图片。应用会检查返回的日期和时间。0.9.4 默认勾选「在这台 Mac 上记住 API Key」。点击「保存并启用」后，同一构建在登录钥匙串解锁时可自动读取。若已有待识别内容，「保存并识别」会提交当前内容。取消勾选可仅在本次运行期间使用。更新临时签名后需要重新填写一次，旧版钥匙串记录保持不变。

DeepSeek 识别图片使用[官方图像理解接口](https://api-docs.deepseek.com/zh-cn/guides/vision/)。若改用其他兼容 OpenAI Chat Completions 的服务，填写服务商的 HTTPS 基础地址或完整的 `/chat/completions` 地址及对应密钥。可随时点击「使用 DeepSeek」恢复预设。

**数据范围**　启用后会向所填服务发送本次提交的文字、单张导入图片或框选区域，以及基准日期、时区和已知的截图时间。临时密钥只保留在内存里，切换地址需重新填写。结束本次使用不会删除原钥匙串记录。调用费用和数据留存取决于服务商。网络失败时可重试或手动填写，不会改用本机 OCR。停止识别不能撤回已经发出的请求。

## 日常使用

- 按 **⌥D** 框选文字或截图。也可以从菜单栏勾号打开输入框，粘贴消息后按 Return。相对日期按截图或选定的消息日期推算。
- 按 **⌥⇧D** 直接填写。菜单栏的「自定义快捷键」可以分别更改两个快捷键。
- 展开候选项可以核对模型摘录的原文、修改时间或切换全天。具体时间的日程未填时长时，保存前提示一次，跳过按 30 分钟处理。
- 勾选要保存的事项，选择日历、提醒事项或两者。Mac 和 iPhone 使用同一 Apple 账户且开启相应 iCloud 同步时，选择 iCloud 日历与提醒列表即可同步。
- 如更新后无法框选，先退出并重开应用，再检查「系统设置 → 隐私与安全性 → 录屏与系统录音」。开发版签名可能随构建变化，需要重新授权。

## 使用系统快捷指令框选（0.9.2 起）

在 Mac 的「快捷指令」中新建「Dot todo 框选」，仅添加一个「截屏」操作，选「交互」，展开箭头，将「所选内容」设为「自定义」。不要选全屏幕或窗口。无需给这条指令另设快捷键。

用 `shortcuts list --show-identifiers` 查到自己创建的指令 UUID，退出 Dot todo，将下面的占位内容替换为该 UUID 后执行并重新打开应用。

```sh
defaults write local.dottodo.capture regionShortcutID -string '替换为指令 UUID'
```

⌥D 运行绑定的指令，返回的图片会用于云端识别。请只绑定自己确认过的截屏操作。Esc 取消，⌥⇧D 仍用于手动填写。菜单栏「备用框选」使用原录屏权限。重建指令后需重新绑定。要恢复原方式，退出应用，执行 `defaults delete local.dottodo.capture regionShortcutID`，再启动。

## 本地构建

需要 Apple Silicon Mac、macOS 14+ 和 Xcode 命令行工具。双击根目录的 `Install.command` 可在临时目录编译并打开系统安装器。也可以在仓库根目录运行以下命令。

```sh
./Scripts/test.sh
./Scripts/build.sh
./Scripts/package.sh
```

构建产物为 `build/Dot todo.app`，安装包和校验文件位于 `build/release/`。单独运行打包脚本会复用已有构建。需要测试窗口交互时，在有桌面会话的 Mac 上运行 `ENTRY_WINDOW_TESTS=1 ./Scripts/test.sh`。

## GitHub 发版

打开 [Publish macOS release](https://github.com/wwuhuasheng/dot-todo/actions/workflows/release.yml)，选择 `main` 并点击 **Run workflow**。工作流使用 GitHub 的 macOS 运行器，可能消耗私有仓库的 Actions 额度。

- **演练**　勾选「仅演练上传与下载」，工作流会用临时草稿验证三个附件，并在结束时清理草稿。
- **正式版**　先更新 `Info.plist` 中的版本号和构建号并推送，运行时保持演练选项关闭。已有版本标签不会被覆盖。

[安装说明](Release.md) · [模拟接口测试](../Tests/CloudChecks.swift)
