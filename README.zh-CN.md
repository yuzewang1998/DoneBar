# DoneBar for macOS

[English](README.md) | **简体中文**

一个 macOS 菜单栏小工具。不开系统通知，也能随时看到 Codex、Claude 和 Antigravity 的任务状态。

**[下载 DMG](https://github.com/yuzewang1998/DoneBar/releases/download/v1.16/DoneBar-1.16-arm64.dmg)** · Apple Silicon · macOS 14 及以上 · [版本说明](https://github.com/yuzewang1998/DoneBar/releases/tag/v1.16)

<p align="center">
  <img src="docs/images/demo-zh.gif" width="708" alt="从任务处理中、Codex 等待回复、Claude Code 完成，到两个应用都有未读消息。查看 Antigravity 的回复后，Claude 的蓝点仍在。">
  <br>
  <sub>演示使用模拟任务，缩短了等待时间。</sub>
</p>

## 菜单栏图标

- **转圈**　应用正在处理任务。同一应用同时跑几个任务，也只显示一个转圈。
- **橙色问号**　本机 Codex 有问题等你回答。
- **绿色对勾**　任务刚刚完成，8 秒后自动收起。
- **蓝点**　有新回复。打开对应会话后，DoneBar 检测到已读才会收起蓝点。

<p align="center">
  <img src="docs/images/menu.png" width="254" alt="Claude 和 Antigravity 各有一个蓝点，读完 Antigravity 的消息后只剩 Claude 的蓝点。">
</p>

## 安装

打开 DMG，把 **DoneBar** 拖入「应用程序」，然后推出磁盘映像。从「应用程序」启动 DoneBar，图标就会出现在菜单栏。

当前预览版使用临时签名，未经 Apple 公证。macOS 可能会阻止首次打开。

<details>
<summary>首次打开时提示「无法验证开发者」</summary>

请先确认下载来源可信、安装包未被篡改。**如果系统提示含有恶意软件、应用已损坏或会损坏电脑，请停止安装。**

1. 尝试打开 DoneBar 后，进入「系统设置」→「隐私与安全性」。
2. 向下滚动到「安全性」，确认提示中的应用是 **DoneBar**。如果有「仍要打开」按钮，点按后再确认「打开」。

<p align="center">
  <img src="docs/images/first-open-zh.png" width="708" alt="操作示意图，左侧选中隐私与安全性，右侧 DoneBar 旁标出仍要打开按钮。">
</p>

如果找不到按钮，请查看 [Apple 官方指南](https://support.apple.com/zh-cn/102445)。如果 Mac 由单位管理，请联系管理员。

</details>

<details>
<summary>从源码构建</summary>

安装 Xcode 命令行开发工具，在仓库根目录执行以下命令。

```sh
./build.sh
open build/DoneBar.app
```

如需长期使用，先退出测试副本，再把 `build/DoneBar.app` 移到「应用程序」。

</details>

## 面板和设置

点菜单栏图标就能看到三个应用的状态。点击某一行会打开对应应用，再从里面选择会话。关掉面板后，DoneBar 仍在菜单栏运行。

<p align="center">
  <img src="docs/images/panel-zh.png" width="304" alt="主面板显示 Claude 和 Antigravity 各有一个未读会话。">
  <img src="docs/images/apps-zh.png" width="304" alt="应用设置显示三个已匹配的应用、独立开关和自动匹配按钮。">
</p>

- **应用**　启动时自动查找常用路径。点「自动匹配」可以重新检查，鼠标悬停可查看路径。每个应用都能单独关闭。
- **已匹配**　表示找到了桌面应用和至少一份可读记录。若显示「等待首次使用」，先在桌面应用里完成一次对话，再重新匹配。
- **显示与提醒**　可以选择是否显示转圈和应用名称。提示音和登录时启动默认关闭。
- **语言**　点设置页右上角的地球图标，选择「跟随系统」「English」或「简体中文」。选择会自动保存。

## 支持范围

| 桌面应用 | 进度与完成 | 常驻蓝点 | 待回复 |
| --- | --- | --- | --- |
| 本机 Codex | 会话事件 | 桌面阅读状态 | 交互式提问卡片 |
| Codex SSH | 通过 Mac 端活动推断 | 取决于本地同步 | 暂不支持 |
| Claude Chat | 根据本机事件和缓存推断 | 取决于缓存的阅读时间 | 暂不支持 |
| Claude Code、Cowork | 根据桌面日志判断，完成提示保留 8 秒 | 暂不支持 | 暂不支持 |
| 独立版 Antigravity | 本地记录 | 根据最后查看时间推断 | 暂不支持 |

Claude 三种模式共用一行。Cowork 仅做过模拟记录测试。普通网页聊天、独立命令行和 Antigravity IDE 不在支持范围内。第三方应用更改记录格式时，提醒可能延迟、漏报或误报。详见[检测原理与限制](docs/detection.zh-CN.md)。

## 隐私和测试

启动后即开始读取已启用应用的本机记录，其中可能包含对话和路径。数据在本机处理，不上传，不另存对话。关闭某个应用的开关会停止它的记录监听。详见[隐私说明](PRIVACY.md)。

运行 `./test.sh` 测试模拟会话。在已登录图形界面的 Mac 上执行 `./test.sh all` 可追加文件监听、时序和界面测试。反馈时请勿上传原始对话、数据库或日志。

## 许可证

本项目采用 [GNU GPL 第 3 版](LICENSE)，仅限第 3 版（`GPL-3.0-only`）。DoneBar 是独立项目，运行时从本机已安装的应用加载对应图标。
