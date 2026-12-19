# LaunchpadReplica

[简体中文](README.md) · [Releases](https://github.com/lilei9370-glitch/LaunchpadReplica/releases) · [Full Chinese manual](docs/MANUAL.zh-CN.md) · [Memory test](docs/PERFORMANCE.zh-CN.md)

A native, offline application launcher for Mac, inspired by the classic Launchpad. Open a translucent 7 × 5 grid, launch an app, and let the launcher quit. Its default mode has no resident launcher process between uses. The interface is in Simplified Chinese.

## Screenshots on a 5K display (2×)

Captured from the running app using built-in macOS apps for the demo, without a personal layout.

![Launcher home with a frosted gray background and an app icon grid](docs/screenshots/grid.png)

![An open folder with built-in macOS app icons inside a rounded panel](docs/screenshots/folder.png)

**v0.1.0 preview download:** `LaunchpadReplica-0.1.0-macos-arm64.zip` contains `Launchpad Replica.app` for Apple silicon. Real-device testing covers macOS 27.3 only. Choose this artifact, not GitHub’s “Source code” archives. Check the ZIP SHA-256 against the release, unzip, verify the app with `codesign --verify --deep --strict`, and drag the unchanged `Launchpad Replica.app` into Applications. The public preview is **not Apple-notarized**. If macOS cannot verify the developer, you can review the tagged source and build it yourself instead. If you have verified the download and choose to trust it, use only Apple’s normal [per-app first-open option](https://support.apple.com/en-us/102445), if macOS offers it. Managed Macs may not. Do not run an app reported as damaged, malicious or signed with a revoked certificate. No system-wide security change is required.

**Build it yourself:** From the matching release tag, run `bash Scripts/build.sh` on your Mac with Apple’s Command Line Tools installed. The default build targets the host architecture and writes `.build/Launchpad Replica.app`; it does not install the app for you.

**Key controls:** Scroll to change pages; use ←/→ with an empty search field; drag horizontally on empty space to swipe. Control-scroll changes spacing and icon size together. Drop near the edge of an icon to reorder; hover over its center until a rounded highlight appears, then drop to make or join a folder. Drag an app outside its folder’s panel to move it out. Right-click an app to hide it; right-click empty space to restore it. Click the outer margin once or a gap inside the grid twice to close. Click outside an open folder to return to the grid.

Search by app name, English alias where available, pinyin or initials. Extra application folders are opt-in; an unplugged drive does not erase your layout. The app does not register a global F4 listener or start at login by default. Both are optional; the built-in hotkey requires resident mode.

**5K test:** On an M4 MacBook Air with 16 GB running macOS 27.3, build 13 on a 5120 × 2880 display measured **34.46 MB physical footprint and 103.65 MB RSS** with the full grid open (steady-state medians). These are different metrics, not additive. This was one short test, not a guarantee or an all-launchers comparison. See the [test notes](docs/PERFORMANCE.zh-CN.md) for peaks and limitations.

Not affiliated with Apple.
