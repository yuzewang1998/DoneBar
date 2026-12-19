# Local data and privacy

DoneBar reads local desktop activity to decide whether to show a spinner, a request for input, a completion or an unread dot. Monitoring starts when the app launches. The three sources are enabled by default. Files can contain private prompts, replies, paths and account or conversation identifiers.

## What the app reads

| Source | Files in your home directory | Purpose |
| --- | --- | --- |
| Codex | `.codex/sessions/`, `.codex/thread_history_1.sqlite`, `.codex/.codex-global-state.sqlite` | Turn state, questions and replies, recent activity, read markers |
| Codex SSH | `Library/Logs/com.openai.codex/` and the local desktop state above | Progress and synced unread markers. DoneBar makes no SSH connection. |
| Claude | `Library/Logs/Claude/main.log` and selected files under `Library/Application Support/Claude/` | Code events, Cowork audit records, Chat event queues and cached running, read and completion timestamps |
| Antigravity | `.gemini/antigravity/brain/`, `.gemini/antigravity/annotations/` and `.gemini/antigravity/conversation_summaries.db` | Final responses, activity, view timestamps and active waiting steps |

An absolute `CODEX_HOME` inherited by DoneBar replaces `.codex`. Claude Chat detection looks in the desktop application's IndexedDB and Local Storage folders. DoneBar also locates installed apps and loads their icons. It does not scan browser profiles.

## What stays on the Mac

- Detection runs locally. The app has no analytics, upload service or automatic crash reporter.
- The monitor parses records in memory. It opens SQLite databases read-only. It does not save copies of your conversations or change the source apps' read status.
- When you click an alert with a session link, DoneBar passes the conversation ID and, for remote Codex sessions, the host ID to the corresponding desktop app through macOS.
- The three built-in voices and Worker mode send only fixed English phrases to macOS speech synthesis. Imported audio is copied to `~/Library/Application Support/DoneBar/Voice/`. Switching modes keeps the clips. Choose **Restore voice** for an event to delete its local copy.
- The three voice presets contain local file mappings only. Selecting a preset reads four clips from the pack you choose.
- OpenPeon import reads the selected local manifest and audio for four supported events. DoneBar keeps the manifest and audio under `~/Library/Application Support/DoneBar/SoundPacks/`. A pack from 1.22 stays in `ImportedPack.plist` in the parent folder. Reimporting a matching ID updates only that copy. Choose **Pack settings → Remove local copy** to delete it. The original folder is untouched.
- macOS stores preferences such as language, enabled apps, sound and display options. Open at login uses the macOS login item service.
- In **Settings → Apps**, switch off a source to stop future scans of that source. An operation already in progress may finish. Pausing Claude affects Chat, Code and Cowork together. Closing the window keeps monitoring active. Use **Quit DoneBar** to stop the app.

Avoid posting raw logs, databases, screenshots of private conversations or real identifiers. Share a minimal synthetic example instead.

## 中文说明

DoneBar 启动即在本机监听，三个应用默认开启。上表所列文件中可能包含提示词、回复、路径、账号或会话标识。程序在内存中解析记录，以只读方式打开数据库，不上传数据、不另存对话、不修改原应用的已读状态。点击带会话链接的提醒时，DoneBar 会通过 macOS 将会话标识交给对应的桌面应用，远程 Codex 会话还会附上主机标识。macOS 保存语言、应用开关和显示偏好等设置。

三种内置合成语音和「工友语音」只将固定英文短句交给 macOS 合成。导入的录音保存在 `~/Library/Application Support/DoneBar/Voice/`，切换模式会保留录音。选择对应事件的「恢复合成语音」可删除本地副本。

声音预设只包含文件映射，应用从用户选择的本地包中读取四段录音。导入 OpenPeon 语音包时，会读取所选清单及四类事件对应的本地音频，副本保存在 `~/Library/Application Support/DoneBar/SoundPacks/`，1.22 版的旧包保留在上级目录的 `ImportedPack.plist` 中。导入相同标识的包只更新对应副本。在「语音包设置 → 移除本地副本」中可以删除副本。原文件夹保持不变。

在「设置 → 应用」关闭开关会停止后续扫描，已开始的操作可能仍会结束。Claude 三种模式共用开关。关闭窗口后监听继续，点电源按钮可退出。请勿把日志、数据库、私人会话截图或真实标识符发到公开问题区。详见[检测原理](docs/detection.zh-CN.md)。
