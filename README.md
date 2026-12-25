<p align="center">
  <a href="https://disklens.jxngrx.com">
    <picture>
      <source srcset="docs/images/banner-dark.png" media="(prefers-color-scheme: dark)">
      <img src="docs/images/banner-light.png" alt="DiskLens: see your disk, clear the junk. A disk map and developer junk cleaner for macOS.">
    </picture>
  </a>
</p>

<p align="center">
  <a href="https://github.com/jxngrx/disklens/releases/latest"><img src="https://img.shields.io/github/v/release/jxngrx/disklens?color=B81E68&label=release" alt="Latest release"></a>
  <a href="https://github.com/jxngrx/disklens/actions/workflows/ci.yml"><img src="https://github.com/jxngrx/disklens/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-3B1F2B" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Mac-Apple%20silicon%20%26%20Intel-3B1F2B" alt="Apple silicon and Intel">
  <img src="https://img.shields.io/badge/Swift-6-F05138" alt="Swift 6">
</p>

<p align="center">
  <a href="https://github.com/jxngrx/disklens/releases/latest/download/DiskLens.dmg"><b>Download for macOS</b></a> ·
  <a href="https://disklens.jxngrx.com">Website</a> ·
  <a href="#what-it-cleans">What it cleans</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

Your Mac says the disk is full, and you have no idea why. Usually it is old Xcode builds, forgotten simulators and a `node_modules` folder in every project you ever cloned.

DiskLens is a native macOS app that draws your whole disk as a map, points out the developer junk, and clears it once you say so.

## See where the space went

Every folder is a box, sized by what it takes up. Click to go in, or press Space on a file to preview it.

<picture>
  <source srcset="site/img/map-dark.webp" media="(prefers-color-scheme: dark)">
  <img src="site/img/map-light.webp" alt="DiskLens treemap with each folder drawn as a box, and .npm marked Rebuildable">
</picture>

A 1.8 M-file scan takes about 12 s. Later launches open from a saved index.

## Know what you are deleting

You see the folder, its size and how it comes back. Nothing runs until you click.

<p align="center"><img src="docs/images/clean.png" width="760" alt="Confirmation sheet for a 5.03 GB node_modules folder, labelled Rebuildable, with a warning that it is deleted permanently"></p>

> [!WARNING]
> **Cleaning is permanent.** It frees the space right away and there is no undo.

## Find what is slowing you down

The heaviest apps and processes, live, with helpers counted under their app. Quit them from the list.

<picture>
  <source srcset="site/img/activity-dark.webp" media="(prefers-color-scheme: dark)">
  <img src="site/img/activity-light.webp" alt="Memory and CPU tab listing the heaviest apps, each with a Quit button">
</picture>

<sub>Screenshots use example data.</sub>

## What it cleans

Only folders that match a rule can be cleaned. Each rule has a label:

- **Safe**: old or temporary files. Tools make new ones when needed.
- **Rebuildable**: comes back with a download or a build.
- **Caution**: may hold something you want. Look before you click.

| | Safe | Rebuildable | Caution |
| --- | --- | --- | --- |
| **Apple** | DerivedData, old iOS DeviceSupport | CocoaPods cache, `Pods` | Xcode Archives |
| **Android** | | Gradle caches, `build`, `.cxx` | Emulators, system images, NDKs |
| **Web and React Native** | Metro cache | npm, Yarn and pnpm caches, `node_modules`, `.next`, `dist` | |
| **Rust and Dart** | | `target`, `.dart_tool` | |
| **Tools and system** | Homebrew cache, app logs | App caches, `~/.cache` | Docker VM disk |

Every rule is in [`rules.json`](Packages/DiskLensCore/Sources/DiskLensCore/Rules/rules.json). Is one missing? [Suggest it](https://github.com/jxngrx/disklens/issues/new?template=cleanup_rule.yml) or [add it yourself](CONTRIBUTING.md#add-a-cleanup-rule).

**Also in the app:** an uninstaller that removes an app with the files it leaves behind, a project list that shows when you last worked on each one, a chart of disk use over time, free space in the menu bar, and light and dark themes.

## Install

1. Download [`DiskLens.dmg`](https://github.com/jxngrx/disklens/releases/latest/download/DiskLens.dmg) and drag the app to Applications.
2. To size protected folders, add DiskLens under **System Settings → Privacy & Security → Full Disk Access**, then relaunch.

Requires macOS 14 or later. DiskLens checks for updates once a day and asks before installing one.

## Build from source

You need Xcode 16 or later.

```sh
git clone https://github.com/jxngrx/disklens.git && cd disklens
brew install xcodegen
xcodegen generate
xcodebuild -project DiskLens.xcodeproj -scheme DiskLens build
```

The core library and command-line tool need no Xcode project:

```sh
cd Packages/DiskLensCore
swift test
swift run disklens --help
```

<details>
<summary>Project layout</summary>

| Path | What it holds |
| --- | --- |
| `App/` | SwiftUI app (treemap, clean sheet, Memory & CPU, menu bar) |
| `Packages/DiskLensCore/` | Scanner, cleanup rules, process list, live index, `disklens` CLI |
| `UITests/` | XCUITest navigation and clean flow |
| `site/` | Landing page and Sparkle appcast |
| `SPEC.md`, `plansetup.md` | Original product spec and build log |

</details>

<details>
<summary>Releasing (maintainers)</summary>

Pushing a tag such as `v0.1.1` builds, signs and notarizes a DMG, publishes it to Releases and updates the Sparkle appcast.

1. Add repo secrets: `DEVID_P12` (base64 Developer ID Application .p12), `DEVID_P12_PASSWORD`, `SPARKLE_PRIVATE_KEY`, and for notarization `APPLE_ID`, `APPLE_APP_PASSWORD`, `APPLE_TEAM_ID`.
2. Set Settings → Pages → Source to **GitHub Actions**.
3. `git tag v0.1.1 && git push origin v0.1.1`

</details>

## Contributing

A good first contribution is a cleanup rule for a tool you use: one entry in a JSON file and a small test. [CONTRIBUTING.md](CONTRIBUTING.md) walks you through it.

Found a bug? [Open an issue](https://github.com/jxngrx/disklens/issues/new/choose). If DiskLens helped you, a star helps other people find it.

---

DiskLens is a product of **DNLabs**, built by [jxngrx](https://jxngrx.com) · [X](https://x.com/jxngrx) · [GitHub](https://github.com/jxngrx)
