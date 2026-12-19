# Contributing to DoneBar

## Reproduce a problem

Record the macOS version, DoneBar version, desktop app and mode, expected indicator and actual indicator. Replace all real content with synthetic events. Include the order of events, especially whether the conversation was opened before a completion arrived. Keep usernames, projects, paths and conversation IDs out of reports.

## Work locally

- `Monitor.swift` reads local records, tracks conversations and watches for changes.
- `DoneBar.swift` contains the menu bar, dashboard, settings and preview checks.
- `SoundPack.swift` validates user-selected OpenPeon folders and stores a local copy. Use generated fixtures in tests. Keep third-party audio out of commits and release artifacts.
- `Tests.swift` builds temporary fixtures and exercises event ordering and detection.
- `Icon.swift` generates the DoneBar app icon at build time.
- `en.lproj` and `zh-Hans.lproj` contain UI strings. Update both, keeping format arguments compatible.

Run these commands from the repository root on an Apple Silicon Mac.

| Command | Coverage |
| --- | --- |
| `./build.sh` | Build the local app and verify its ad-hoc signature |
| `./package-dmg.sh` | Build a fresh app, verify the disk image and write the DMG and SHA-256 checksum to `build/` |
| `./test.sh` | Core tests with temporary files and SQLite fixtures |
| `./test.sh watch` | Core tests plus file changes and event timing |
| `./test.sh ui` | UI rendering, language switching, state transitions and timers |
| `./test.sh all` | All of the above tests, including UI checks |

UI tests need a logged-in desktop. They can load installed app icons. Tests use synthetic activity records and do not require real conversations or accounts. The GitHub workflow builds the app and runs core tests. Run timing and UI checks locally before a release.

## Review checklist

- Keep message text out of persistent storage, logs, issue reports and screenshots.
- Verify concurrent chats, late events, restart, pause and resume. One chat being read must not clear another chat.
- Add a small regression fixture when changing a parser. Distinguish tests from real-device observations.
- Keep a single menu bar icon per app and make sure both languages fit.
- Submit changes under the [project license](LICENSE).
