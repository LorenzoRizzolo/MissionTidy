<div align="center">

# 🪟 MissionTidy

**Close and minimize windows right from Mission Control.**

Hover a window in Mission Control, click ✕ or −, and keep going. Mission Control stays open the whole time.

![macOS](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)
![Size](https://img.shields.io/badge/binary-~200KB-blue)
![Dependencies](https://img.shields.io/badge/dependencies-0-brightgreen)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

<!-- 👉 Add a demo GIF here, it is the #1 thing that earns stars:
<img src="docs/demo.gif" width="720" alt="MissionTidy demo">
-->

</div>

---

## Why

Mission Control is great for *seeing* every window, but useless for *cleaning them up*.
You spot ten forgotten Finder windows, and closing them means leaving Mission Control,
focusing each window, pressing ⌘W, then reopening Mission Control. Every single time.

MissionTidy adds the missing buttons. It is a tiny menu bar app: no Dock icon, no settings window, and no network access.

## Features

- **✕ Close** a window straight from its thumbnail
- **− Minimize** a window without leaving Mission Control
- **Keyboard shortcuts** for whatever is under the pointer:

  | Shortcut | Action |
  |---|---|
  | <kbd>⌘</kbd> <kbd>W</kbd> | Close window |
  | <kbd>⌘</kbd> <kbd>M</kbd> | Minimize window |
  | <kbd>⌘</kbd> <kbd>Q</kbd> | Quit the window's app |

- **Configurable layout:** by default the buttons sit centred, just above the window title, so they stay visible even when thumbnails overlap; from the menu bar (**Button position**) you can move them to the top-left or top-right corner instead
- **Multi-display aware**
- **Lightweight:** native Swift + AppKit, ~200 KB, zero dependencies
- **Universal:** runs natively on Apple Silicon and Intel Macs
- **Private:** needs only the Accessibility permission, not Screen Recording, and never touches the network
- **Launch at login** toggle in the menu
- **English and Italian** UI, following your system language

## Installation

### Download (recommended)

1. Download **MissionTidy.zip** from the [latest release](https://github.com/LorenzoRizzolo/MissionTidy/releases/latest).
2. Unzip it and move **MissionTidy.app** to `/Applications`.
3. MissionTidy is open source but not notarized by Apple, so macOS blocks the first launch.
   Remove the download quarantine once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/MissionTidy.app
   ```

   (Alternatively: try to open it, then go to **System Settings → Privacy & Security** and click **Open Anyway**.)

### Build from source

You only need the Xcode **Command Line Tools**. The full Xcode is not required.

```bash
xcode-select --install          # if you don't have them yet
git clone https://github.com/LorenzoRizzolo/MissionTidy.git
cd MissionTidy
./scripts/build-app.sh --install
open /Applications/MissionTidy.app
```

### Grant Accessibility access

On first launch macOS asks for permission. Enable **MissionTidy** in
**System Settings → Privacy & Security → Accessibility**.
The app starts working as soon as the switch is on. You don't need to restart it.

## Usage

1. Open Mission Control (<kbd>F3</kbd>, <kbd>⌃</kbd> <kbd>↑</kbd>, or a three/four-finger swipe up).
2. Hover any window.
3. Click the red **✕** to close it or the yellow **−** to minimize it, or use the shortcuts above.

The MissionTidy icon in the menu bar lets you pause MissionTidy, enable launch at login, or quit.

## How it works

Mission Control is part of the system and has no plugin API, so MissionTidy works alongside it
using only public macOS Accessibility features:

```
┌──────────────────┐   AX tree    ┌────────────────────┐
│  Mission Control │ ───────────▶ │ MissionControl     │  which thumbnails are on
│ (Dock/WindowMgr) │              │ Monitor            │  screen, and where
└──────────────────┘              └─────────┬──────────┘
                                            │
              ┌─────────────────────────────┼─────────────────────────────┐
              ▼                             ▼                             ▼
     ┌─────────────────┐          ┌──────────────────┐          ┌──────────────────┐
     │ Overlay panel   │          │ CGEventTap       │          │ WindowResolver   │
     │ draws ✕ and −   │          │ catches clicks & │ ───────▶ │ thumbnail → real │
     │ above MC        │          │ ⌘W/⌘M/⌘Q         │          │ window → AXPress │
     └─────────────────┘          └──────────────────┘          └──────────────────┘
```

1. **Detection.** While Mission Control is open, the Dock exposes an accessibility group with
   `AXIdentifier = "mc"`. Up to macOS 15 the window thumbnails live inside it. On **macOS 26/27** they
   moved to the `WindowManager` process (`mc.display` → `AXButton`). MissionTidy reads both.
2. **Overlay.** A click-through panel at the assistive-technology window level draws the buttons above Mission Control.
3. **Input.** A session event tap intercepts clicks on the buttons and the shortcuts, then swallows them so Mission Control doesn't close.
4. **Action.** Each thumbnail is matched to its real window by app (bundle id), then title, then aspect ratio.
   MissionTidy then presses the window's close button or sets `AXMinimized` through Accessibility.

## Compatibility

| macOS | Status |
|---|---|
| 27 | ✅ Tested |
| 26 | Should work (same WindowManager layout) |
| 13 – 15 | Should work (Dock layout). Reports welcome! |

If it doesn't work on your version, please [open an issue](../../issues) and attach a diagnostic report (see below).

## Troubleshooting

<details>
<summary><b>Nothing appears in Mission Control</b></summary>

Check that MissionTidy is enabled in **Privacy & Security → Accessibility**, and that the menu bar
icon isn't paused. Then generate a diagnostic report: choose
**Diagnostics: record on next Mission Control opening** from the menu (or run
`defaults write local.missiontidy diagnose -bool true`) and open Mission Control.
The report is saved to `~/Library/Logs/MissionTidy/mission-control-tree.txt`.
</details>

<details>
<summary><b>It stopped working after I rebuilt the app</b></summary>

Local builds are ad-hoc signed, so macOS treats every new build as a different app. The old
permission switch stays on but no longer applies. Reset it and enable it again:

```bash
tccutil reset Accessibility local.missiontidy
```
</details>

<details>
<summary><b>The wrong window was closed</b></summary>

This can only happen when the same app has several windows with an identical title *and* identical proportions.
Please open an issue with a diagnostic report.
</details>

## Project structure

```
Sources/MissionTidy/
├── main.swift                    entry point (accessory app, no Dock icon)
├── AppDelegate.swift             menu bar, hover tracking, actions
├── MissionControlMonitor.swift   detects Mission Control, reads thumbnails
├── WindowResolver.swift          thumbnail → real window; close / minimize / quit
├── Overlay.swift                 the floating ✕ and − buttons
├── EventTap.swift                click & shortcut interception
├── Diagnostics.swift             diagnostic report
└── AX.swift                      Accessibility API helpers
scripts/build-app.sh              builds and signs MissionTidy.app
```

## Roadmap

- [x] Downloadable build on GitHub Releases
- [ ] Signed & notarized build
- [ ] Homebrew cask
- [ ] Configurable shortcuts
- [x] Configurable button position
- [ ] Hide app (<kbd>⌘</kbd> <kbd>H</kbd>) and full-screen toggle
- [ ] More localizations

## Contributing

Issues and pull requests are very welcome, especially compatibility reports for other macOS versions.
To hack on it:

```bash
swift build                 # debug build
./scripts/build-app.sh      # produce build/MissionTidy.app
```

## Disclaimer

MissionTidy is an independent project and is not affiliated with or endorsed by Apple.
It uses one private but long-stable call (`_AXUIElementGetWindow`) to map accessibility windows to window IDs.

## License

[MIT](LICENSE)

---

<div align="center">

If MissionTidy saves you a few clicks a day, consider giving it a ⭐. It really helps!

</div>
