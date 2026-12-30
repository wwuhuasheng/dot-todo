# Dot todo

框选屏幕上的消息，用自选的云端 AI 提取时间、地点和事项，核对后添加到日历或提醒事项。

**[下载已发布版本](https://github.com/wwuhuasheng/dot-todo/releases/latest)** · Apple Silicon · macOS 14+

云端 AI 识别需要 0.9.1 或更高版本。请先核对版本号，再下载 `.pkg`，双击安装，从「应用程序」打开 Dot todo。当前开发版未获 Apple 公证，系统可能提示安全确认。

| 快捷键 | 用途 |
| --- | --- |
| **⌥D** | 框选消息，松手识别 |
| **⌥⇧D** | 快速填写日程或提醒 |
| **Esc** | 取消框选 |

**默认使用 DeepSeek Flash**。在菜单栏「AI 识别设置」填入自己的 [DeepSeek API Key](https://platform.deepseek.com/api_keys)，点击「测试图片」后保存。也可自定义兼容 OpenAI Chat Completions 的视觉模型。默认框选需要录屏权限。

默认将 API Key 存在 Mac 登录钥匙串，同一构建重启后可自动沿用。取消勾选可仅在本次运行使用。更新后若签名改变，需重新填写密钥。

在菜单栏「框选方式」中可测试并绑定[系统快捷指令框选](Docs/Guide.md)。绑定后仍按 ⌥D，菜单栏保留原来的备用框选。

框选区域、导入的图片或提交的文字会发送给所选服务，可能产生费用。核对并确认后才写入系统。⌥⇧D 手动填写无需联网或密钥。

[使用与开发](Docs/Guide.md) · [一键发版](https://github.com/wwuhuasheng/dot-todo/actions/workflows/release.yml)
