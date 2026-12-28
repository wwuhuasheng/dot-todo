# 使用与开发

## 日常使用

- 按 **⌥D** 框选文字或截图。也可以从菜单栏勾号打开输入框，粘贴消息后按 Return。相对日期按截图或选定的消息日期推算。
- 按 **⌥⇧D** 直接填写。菜单栏的「自定义快捷键」可以分别更改两个快捷键。
- 展开候选项可以核对原文、修改时间或切换全天。具体时间的日程未填时长时，保存前提示一次，跳过按 30 分钟处理。
- 勾选要保存的事项，选择日历、提醒事项或两者。Mac 和 iPhone 使用同一 Apple 账户且开启相应 iCloud 同步时，选择 iCloud 日历与提醒列表即可同步。
- 如更新后无法框选，先退出并重开应用，再检查「系统设置 → 隐私与安全性 → 录屏与系统录音」。开发版签名可能随构建变化，需要重新授权。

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

[安装说明](Release.md) · [消息测试用例](../Tests/MessageChecks.swift)
