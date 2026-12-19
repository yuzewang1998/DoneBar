# DoneBar for macOS

**English** | [简体中文](README.zh-CN.md)

A small macOS menu bar app for Codex, Claude, and Antigravity. See which app is busy, has a new reply, or needs your input, even with notifications off.

**[Download the DMG](https://github.com/yuzewang1998/DoneBar/releases/download/v1.27/DoneBar-1.27-arm64.dmg)** · Apple Silicon · macOS 14+ · [Release notes](https://github.com/yuzewang1998/DoneBar/releases/tag/v1.27)

<p align="center">
  <img src="docs/images/demo-en.gif" width="708" alt="DoneBar shows work in progress, a Codex question, a completed Claude Code task, then two unread replies. Reading the Antigravity reply leaves Claude’s dot in place.">
  <br>
  <sub>Demo with simulated tasks and shortened wait times.</sub>
</p>

## In the menu bar

- **Robot** — No tasks or alerts are showing. Click to open the panel.
- **Spinner** — One per busy app. Under **Settings → Display → Running tasks**, choose per-app counts, a total, both or neither. Counts appear from two tasks. Tasks waiting for input or approval are excluded. An alert can hide an app’s spinner while its other running tasks still contribute to the total.
- **Orange question mark** — Codex needs a reply or Antigravity has a pending approval.
- **Green check** — A task just finished. The check clears after eight seconds or when the longer corner alert expires.
- **Blue dot** — You have an unread reply. The dot stays until DoneBar detects that you’ve read it.

<p align="center">
  <img src="docs/images/menu-marks.png" width="226" alt="Idle robot and completion badges on light and dark menu bars.">
  <br>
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

Click an alert icon to open the matching conversation in Codex (local or SSH) or Claude (Chat, Code or Cowork). DoneBar opens the app for Antigravity or when a session link is unavailable. Support depends on the installed app version. Clicking the label prioritizes requests for input, then the newest alert. When DoneBar is idle or only shows spinners, clicking opens the panel. Right-click or Control-click to see the panel at any time. Opening an app leaves its unread dots in place until the conversations are read.

<p align="center">
  <img src="docs/images/panel-en.png" width="304" alt="The panel shows one unread conversation each for Claude and Antigravity.">
  <img src="docs/images/apps-en.png" width="304" alt="Settings shows three matched apps, individual switches and Auto-match.">
</p>

- **Apps** — DoneBar checks common local paths on launch. Use **Auto-match** to check again, hover over a row to see its paths, or turn off individual apps.
- **Matched** means DoneBar found the app and a readable activity file. If you see **No activity yet**, finish a conversation in the desktop app and try again.
- **Display** — Show progress spinners and app names. Set corner alerts to **All screens** (default) or **Main only** and choose 5, 10, 15, 30, 60 or 120 seconds. A new alert replaces only its own app’s spinner.
- **Sounds** — Choose a default sound or pick one per app. Ordinary alerts arriving within 1.5 seconds share one banner and one sound. Click a row to open that conversation when supported. The other rows stay on all selected displays. Requests for input appear first and can interrupt an ordinary sound.
- **Worker voice** — Turn on **Alert sound** and choose **Worker** in the sound menu. Your Mac speaks short English lines for starts, completions, requests and detected failures. Select an event in that menu to preview or import a clip (up to 8 seconds and 5 MB). Choose a duration to return to the chime.
- **Language** — In **Settings**, click the globe in the upper right and choose **System Default**, **English**, or **简体中文** (Simplified Chinese). DoneBar remembers your choice.

## Voice alerts

New installations start with **Orc Peon (TTS)** enabled. Your Mac speaks short English cues when work starts, finishes, needs your input or fails. DoneBar sends only fixed phrases to macOS speech synthesis. It includes no game recordings. Existing choices, including mute, are preserved.

<p align="center">
  <img src="docs/images/alerts-en.png" width="304" alt="Display settings with 30-second alerts on all screens.">
  <img src="docs/images/sounds-en.png" width="304" alt="Sounds settings with a voice selector and preview button for each app.">
</p>

Right-click DoneBar → **Settings → Sounds → Alert sound**. Choose **Preview voice** to hear each event. Orc Peon, Human Peasant and Brewmaster use built-in macOS voices. The voice may vary with the voices installed on your Mac.

Pick a sound on each app’s row and click the play button to preview it. Try Orc Peon for Codex, Human Peasant for Claude and Brewmaster for Antigravity. Chat, Code and Cowork share the Claude setting. **Use default** follows the global selection. Switch off **Alert sound** to keep only visual alerts.

### Bring your own sounds

Try the optional synthesized WAVs [Wood](docs/sounds/wood.wav), [Harp](docs/sounds/harp.wav) and [Porcelain](docs/sounds/porcelain.wav). Download a file, select **Worker**, then choose an event and **Import audio**. These files are [generated from sine waves](docs/sounds/render.py) and available under GPL-3.0-only. They are separate from the three speech themes.

In **Settings → Sounds**, enable **Alert sound**, open its menu and choose **Import OpenPeon pack**. Select an unpacked folder or its `openpeon.json`. Review the author, declared license and events before importing. Pick a theme directly in the sound menu. DoneBar remembers your selection across restarts. Importing a pack with the same ID updates only that theme. Choose **Worker** to return to your individual clips.

For a fixed clip per event, under **Alert sound → Set up a voice preset**, choose Orc Peon (`peon`), Human Peasant (`peasant`) or Pandaren Brewmaster (`wc3_brewmaster`). Select the matching local English pack folder or its `openpeon.json`. DoneBar keeps the original manifest and credits. These mappings contain no recordings. Use **Import OpenPeon pack** for the pack's default selection instead.

DoneBar reads four [OpenPeon 1.0](https://openpeon.com/spec) events for work starting, finishing, needing input or failing. Missing events stay silent. Compatible clips play at random, avoiding consecutive repeats. **Pack settings** includes previews, volume, event switches and credits.

[Browse third-party packs](https://openpeon.com/packs). Use only recordings you have permission to use. The GPL applies to DoneBar code. Third-party audio has its own terms and is never bundled or downloaded by DoneBar.

## What works

| Desktop app | Progress and completion | Unread dots | Input prompts |
| --- | --- | --- | --- |
| Codex on this Mac | Local session events | Desktop read state | Interactive question cards |
| Codex over SSH | Inferred from local desktop activity | When the Mac receives a read state | No |
| Claude Chat | Local events and the cached sidebar running state | When cached read times are available | No |
| Claude Code and Cowork | Desktop logs, temporary green check | No | No |
| Antigravity standalone | Local transcript | Estimated from last view time | Waiting steps in the local summary |

Claude modes share one row. Cowork has been tested with synthetic events. Browser chats, standalone CLIs and Antigravity IDE are outside the supported scope. App updates can change these internal formats and cause missed or delayed alerts. A check marks the end of a turn. You still need to review the result.

## Local data

Monitoring starts on launch for enabled apps. Local activity files can contain private messages and paths. DoneBar processes them on your Mac. It sends no telemetry, saves no conversation copies and does not require notification or Accessibility permission. Review [the data sources and limitations](PRIVACY.md) before running it.

## Develop

Run `./test.sh` for isolated monitor tests or `./test.sh all` for file events, timing checks and UI tests on a logged-in Mac. See [Contributing](CONTRIBUTING.md) for the source map and reporting guidelines.

## License

[GNU GPL version 3 only](LICENSE) (`GPL-3.0-only`). DoneBar is an independent project. Other apps' names and icons identify the products shown. The app loads their icons from local installations.
