<h1 align="center">DiskLens</h1>
<p align="center"><b>See where your disk went. Clear developer junk. Find what eats your memory.</b></p>
<p align="center">
  <a href="https://github.com/jxngrx/disklens/releases/latest/download/DiskLens.dmg">Download for macOS</a> ·
  <a href="https://disklens.jxngrx.com">Website</a> ·
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

<picture>
  <source srcset="site/img/map-dark.webp" media="(prefers-color-scheme: dark)">
  <img src="site/img/map-light.webp" alt="DiskLens treemap">
</picture>

DiskLens is a native macOS app that maps your whole disk as a zoomable treemap, then clears the junk developers collect: Xcode DerivedData, simulators, `node_modules`, Gradle, Pods, Cargo targets, Docker and more. It also shows the apps and processes using the most memory and CPU.

> **Cleaning is permanent.** DiskLens shows exactly what it will delete and asks first, but there is no undo.

## Features

- **Fast treemap.** First boxes in under a second. A 1.8 M-file scan takes about 12 s, and later launches open from a saved index.
- **Quick preview.** Click a file or press Space to see videos, photos and documents in Quick Look.
- **Memory & CPU.** The heaviest apps and processes, live, with helpers counted under their app. Quit or force quit from the list.
- **Careful cleaning.** Only folders that match a rule can be cleaned. Each is labelled Safe, Rebuildable or Caution, and nothing runs until you confirm.
- **Built for developers.** Per-ecosystem cleanup rules, simulators and Android kits, Docker, and projects with "last worked on".
- **App uninstaller.** Removes an app with the caches and support files it leaves behind. macOS may ask for an administrator password.
- **Growth chart and menu bar** readout of your free space.
- **Light and dark themes** that follow the system.
- **Auto-updates** through Sparkle.

| See it before it goes | Find what is slowing you down |
| --- | --- |
| ![Clean confirmation sheet](site/img/clean-light.webp) | ![Memory and CPU tab](site/img/activity-light.webp) |

## Install

1. Download [`DiskLens.dmg`](https://github.com/jxngrx/disklens/releases/latest/download/DiskLens.dmg) and drag the app to Applications.
2. To size protected folders, add DiskLens under **System Settings → Privacy & Security → Full Disk Access**, then relaunch. The app links you there when a clean fails for permission.

DiskLens checks for updates once a day and asks before installing one. To check now, choose **DiskLens → Check for Updates…**.

Requires macOS 14 or later.

## Build from source

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project DiskLens.xcodeproj -scheme DiskLens build
```

Core library and CLI:

```sh
cd Packages/DiskLensCore
swift build && swift test
swift run disklens --help
```

## Project layout

| Path | What it holds |
| --- | --- |
| `App/` | SwiftUI app (treemap, clean sheet, Memory & CPU, menu bar) |
| `Packages/DiskLensCore/` | Scanner, cleanup rules, process list, live index, `disklens` CLI |
| `UITests/` | XCUITest navigation and clean flow |
| `site/` | Landing page and Sparkle appcast |
| `SPEC.md`, `plansetup.md` | Product spec and build log |

## Releasing

Pushing a tag such as `v0.1.1` builds, signs and notarizes a DMG, publishes it to Releases and updates the Sparkle appcast.

1. Add repo secrets: `DEVID_P12` (base64 Developer ID Application .p12), `DEVID_P12_PASSWORD`, `SPARKLE_PRIVATE_KEY`, and for notarization `APPLE_ID`, `APPLE_APP_PASSWORD`, `APPLE_TEAM_ID`.
2. Set Settings → Pages → Source to **GitHub Actions**.
3. `git tag v0.1.1 && git push origin v0.1.1`

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

---

DiskLens is a product of **DNLabs**, built by [jxngrx](https://jxngrx.com) · [X](https://x.com/jxngrx) · [GitHub](https://github.com/jxngrx)
