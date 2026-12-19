# DoneBar for macOS

[English](README.md) | **简体中文**

一个 macOS 菜单栏小工具。不开系统通知，也能随时看到 Codex、Claude 和 Antigravity 的任务状态。

**[下载 DMG](https://github.com/yuzewang1998/DoneBar/releases/download/v1.27/DoneBar-1.27-arm64.dmg)** · Apple Silicon · macOS 14 及以上 · [版本说明](https://github.com/yuzewang1998/DoneBar/releases/tag/v1.27)

<p align="center">
  <img src="docs/images/demo-zh.gif" width="708" alt="从任务处理中、Codex 等待回复、Claude Code 完成，到两个应用都有未读消息。查看 Antigravity 的回复后，Claude 的蓝点仍在。">
  <br>
  <sub>演示使用模拟任务，缩短了等待时间。</sub>
</p>

## 菜单栏图标

- **小机器人**　当前没有显示任务或提醒。点击可打开面板。
- **转圈**　应用正在处理任务。每个应用只显示一个转圈。「设置 → 显示 → 运行任务数」可选不显示、按应用、仅总数或两者都显示。数字从 2 开始显示，排除等待输入或授权的任务。提醒优先显示，该应用其他运行中的会话仍计入总数。
- **橙色问号**　本机 Codex 在等你回复，或独立版 Antigravity 在等你授权。
- **绿色对勾**　任务刚刚完成，8 秒后自动收起。悬浮提醒超过 8 秒时，对勾跟随悬浮时长。
- **蓝点**　有新回复。打开对应会话后，DoneBar 检测到已读才会收起蓝点。

<p align="center">
  <img src="docs/images/menu-marks.png" width="226" alt="浅色和深色菜单栏中的空闲小机器人和完成角标。">
  <br>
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

点击提醒图标会尝试打开 Codex（本机或 SSH）或 Claude（Chat、Code、Cowork）的对应会话，效果取决于桌面应用版本。Antigravity 或缺少会话链接时会切换到应用。点文字优先打开待授权或待回复的应用，其次打开最近有提醒的应用。只有转圈或空闲时，点击会展开面板。随时可以右键或按住 Control 点击打开面板。切换应用不会直接清除蓝点。

<p align="center">
  <img src="docs/images/panel-zh.png" width="304" alt="主面板显示 Claude 和 Antigravity 各有一个未读会话。">
  <img src="docs/images/apps-zh.png" width="304" alt="应用设置显示三个已匹配的应用、独立开关和自动匹配按钮。">
</p>

- **应用**　启动时自动查找常用路径。点「自动匹配」可以重新检查，鼠标悬停可查看路径。每个应用都能单独关闭。
- **已匹配**　表示找到了桌面应用和至少一份可读记录。若显示「等待首次使用」，先在桌面应用里完成一次对话，再重新匹配。
- **显示**　可选择是否显示转圈和应用名称。待处理、未读和完成标记只取代对应应用的转圈。悬浮提醒默认显示在所有屏幕，可切换为「仅主屏」。悬浮时长可选 5、10、15、30、60、120 秒。
- **声音**　可选择默认声音，或为每个应用单独设置。1.5 秒内到达的普通提醒合并显示，只响一次。点击某行会尝试打开对应会话，其他行继续保留在所选屏幕上。待处理的请求排在前面，可打断普通提示音。
- **工友语音**　打开「播放提示音」，在时长菜单中选「工友语音」。开工、完成、等待操作、任务失败各有一句英文语音。再次打开菜单，选择相应事件即可试听或导入录音（最长 8 秒，最大 5 MB）。选回时长即可恢复铃声。
- **语言**　点设置页右上角的地球图标，选择「跟随系统」「English」或「简体中文」。选择会自动保存。

## 语音提醒

全新安装默认开启**兽族苦工（合成）**。开工、完成、等待操作和失败各有一句英文提示。DoneBar 只把固定短句交给 macOS 合成，不附带游戏原声。升级时会保留已保存的主题和静音选择。

<p align="center">
  <img src="docs/images/alerts-zh.png" width="304" alt="显示设置中选择了所有屏幕，悬浮时长为 30 秒。">
  <img src="docs/images/sounds-zh.png" width="304" alt="声音设置中有三行应用，各自带有声音选择和试听按钮。">
</p>

右键点击菜单栏图标，进入「设置 → 声音 → 播放提示音」，在下拉菜单里选择「试听语音」即可逐句试听。内置兽族苦工、人族农民、熊猫酒仙三种合成语音，音色取决于 Mac 上安装的系统声音。

每个应用占一行，可分别选择语音、已导入的语音包或铃声，点击右侧播放按钮试听。例如 Codex 用兽族苦工，Claude 用人族农民，Antigravity 用熊猫酒仙。Claude 的 Chat、Code 和 Cowork 共用一项。选择「跟随全局」即可取消单独配置。关闭「播放提示音」可只保留视觉提醒。

### 导入语音包

另有三段可选的原创合成铃声 [木音](docs/sounds/wood.wav)、[竖琴](docs/sounds/harp.wav) 和 [瓷音](docs/sounds/porcelain.wav)。下载 WAV 后，选「工友语音」和对应事件，再导入音频。铃声由[脚本](docs/sounds/render.py)用正弦波合成，按 GPL-3.0-only 提供，与内置合成语音独立。

在「设置 → 声音」中打开「播放提示音」，点击旁边的下拉菜单，选择「导入 OpenPeon 语音包」。选中解压后的文件夹或其中的 `openpeon.json`，查看作者、声明的许可和适用事件后导入。可在提示音菜单中直接切换多个声音主题，重启后保留上次选择。导入相同标识的包只更新对应主题。切回「工友语音」就能使用原先单独导入的录音。

可在「播放提示音 → 设置声音预设」中选择兽族苦工（`peon`）、人族农民（`peasant`）或熊猫酒仙（`wc3_brewmaster`）。选择对应的本地英文语音包文件夹或其中的 `openpeon.json`，每个事件将使用一段固定录音，原清单和署名保留。预设不含录音。若希望沿用语音包的原始分组和随机播放规则，请使用「导入 OpenPeon 语音包」。

支持 [OpenPeon 1.0](https://openpeon.com/spec) 中的开工、完成、等待操作和任务失败。缺少的事件保持静音。有多段可选录音时随机播放，避免连续重复。「语音包设置」提供试听、音量、事件开关和来源信息。

可在 [OpenPeon 目录](https://openpeon.com/packs) 查看第三方语音包。请只使用有权使用的录音。GPL 适用于 DoneBar 代码，第三方录音遵循各自的许可。DoneBar 不附带或自动下载这些录音。

## 支持范围

| 桌面应用 | 进度与完成 | 常驻蓝点 | 待回复 |
| --- | --- | --- | --- |
| 本机 Codex | 会话事件 | 桌面阅读状态 | 交互式提问卡片 |
| Codex SSH | 通过 Mac 端活动推断 | 取决于本地同步 | 暂不支持 |
| Claude Chat | 本机事件及侧栏缓存的运行状态 | 取决于缓存的阅读时间 | 暂不支持 |
| Claude Code、Cowork | 根据桌面日志判断，显示临时绿色对勾 | 暂不支持 | 暂不支持 |
| 独立版 Antigravity | 本地记录 | 根据最后查看时间推断 | 本机会话摘要中的待授权步骤 |

Claude 三种模式共用一行。Cowork 仅做过模拟记录测试。普通网页聊天、独立命令行和 Antigravity IDE 不在支持范围内。第三方应用更改记录格式时，提醒可能延迟、漏报或误报。详见[检测原理与限制](docs/detection.zh-CN.md)。

## 隐私和测试

启动后即开始读取已启用应用的本机记录，其中可能包含对话和路径。数据在本机处理，不上传，不另存对话。关闭某个应用的开关会停止它的记录监听。详见[隐私说明](PRIVACY.md)。

运行 `./test.sh` 测试模拟会话。在已登录图形界面的 Mac 上执行 `./test.sh all` 可追加文件监听、时序和界面测试。反馈时请勿上传原始对话、数据库或日志。

## 许可证

本项目采用 [GNU GPL 第 3 版](LICENSE)，仅限第 3 版（`GPL-3.0-only`）。DoneBar 是独立项目，运行时从本机已安装的应用加载对应图标。
