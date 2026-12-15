# DoneBar for macOS

**English** | [简体中文](README.zh-CN.md)

A small macOS menu bar app for Codex, Claude, and Antigravity. See which app is busy, has a new reply, or needs your input, even with notifications off.

**[Download the DMG](https://github.com/yuzewang1998/DoneBar/releases/download/v1.16/DoneBar-1.16-arm64.dmg)** · Apple Silicon · macOS 14+ · [Release notes](https://github.com/yuzewang1998/DoneBar/releases/tag/v1.16)

<p align="center">
  <img src="docs/images/demo-en.gif" width="708" alt="DoneBar shows work in progress, a Codex question, a completed Claude Code task, then two unread replies. Reading the Antigravity reply leaves Claude’s dot in place.">
  <br>
  <sub>Demo with simulated tasks and shortened wait times.</sub>
</p>

## In the menu bar

- **Spinner** — One per busy app, even when several tasks are running.
- **Orange question mark** — A local Codex task is waiting for your answer.
- **Green check** — A task just finished. The check clears after eight seconds.
- **Blue dot** — You have an unread reply. The dot stays until DoneBar detects that you’ve read it.

<p align="center">
  <img src="docs/images/menu.png" width="254" alt="Claude and Antigravity each have a blue dot. After reading Antigravity, only Claude’s dot remains.">
</p>

## Install

Open the DMG, drag **DoneBar** to **Applications**, then eject the disk image. Launch DoneBar from Applications and look for its icon in the menu bar.

This preview has an ad hoc signature and hasn’t been notarized by Apple. macOS may block the first launch.

<details>
<summary>First launch · macOS can’t verify the developer</summary>

Continue only if you trust the source and have verified the download. **Stop if macOS reports malware, says DoneBar is damaged, or warns that it will harm your Mac.**

1. After the first attempt to open DoneBar, go to **System Settings → Privacy & Security**.
2. Scroll to **Security**. Check that the message names **DoneBar**. If **Open Anyway** is available, select it and confirm **Open**.

<p align="center">
  <img src="docs/images/first-open-en.png" width="708" alt="Illustration of Privacy &amp; Security with the Open Anyway button next to DoneBar.">
</p>

If the button is missing, see [Apple’s guide](https://support.apple.com/en-us/102445). On a managed Mac, contact your administrator.

</details>

<details>
<summary>Build from source</summary>

Install the Xcode Command Line Tools. From the repository root, run

```sh
./build.sh
open build/DoneBar.app
```

The script builds and signs a local copy using system frameworks and SQLite. To keep using it, quit the test copy and move `build/DoneBar.app` to Applications.

</details>

## Panel and settings

Click DoneBar in the menu bar to see all three apps. Click a row to open that app, then select the conversation there. Closing the panel keeps DoneBar running.

<p align="center">
  <img src="docs/images/panel-en.png" width="304" alt="The panel shows one unread conversation each for Claude and Antigravity.">
  <img src="docs/images/apps-en.png" width="304" alt="Settings shows three matched apps, individual switches and Auto-match.">
</p>

- **Apps** — DoneBar checks common local paths on launch. Use **Auto-match** to check again, hover over a row to see its paths, or turn off individual apps.
- **Matched** means DoneBar found the app and a readable activity file. If you see **No activity yet**, finish a conversation in the desktop app and try again.
- **Display & Alerts** — Choose whether to show spinners and app names. Sound and Open at login are off by default.
- **Language** — In **Settings**, click the globe in the upper right and choose **System Default**, **English**, or **简体中文** (Simplified Chinese). DoneBar remembers your choice.

## What works

| Desktop app | Progress and completion | Unread dots | Input prompts |
| --- | --- | --- | --- |
| Codex on this Mac | Local session events | Desktop read state | Interactive question cards |
| Codex over SSH | Inferred from local desktop activity | When the Mac receives a read state | No |
| Claude Chat | Inferred from local events and cache | When cached read times are available | No |
| Claude Code and Cowork | Desktop logs, 8-second completion alert | No | No |
| Antigravity standalone | Local transcript | Estimated from last view time | No |

Claude modes share one row. Cowork has been tested with synthetic events. Browser chats, standalone CLIs and Antigravity IDE are outside the supported scope. App updates can change these internal formats and cause missed or delayed alerts. A check marks the end of a turn. You still need to review the result.

## Local data

Monitoring starts on launch for enabled apps. Local activity files can contain private messages and paths. DoneBar processes them on your Mac. It sends no telemetry, saves no conversation copies and does not require notification or Accessibility permission. Review [the data sources and limitations](PRIVACY.md) before running it.

## Develop

Run `./test.sh` for isolated monitor tests or `./test.sh all` for file events, timing checks and UI tests on a logged-in Mac. See [Contributing](CONTRIBUTING.md) for the source map and reporting guidelines.

## License

[GNU GPL version 3 only](LICENSE) (`GPL-3.0-only`). DoneBar is an independent project. Other apps' names and icons identify the products shown. The app loads their icons from local installations.
