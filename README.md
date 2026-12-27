<div align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128_2x.png" width="128" alt="DiskLens app icon">
  <h1>DiskLens</h1>
  <p><b>See your disk. Clear the junk.</b></p>
  <p>A free, open-source disk map and cleaner for macOS.<br>
  Find what fills your Mac, check it, and clear caches, logs, temporary files and old builds.</p>
  <p>
    <a href="https://github.com/jxngrx/disklens/releases/latest"><img src="https://img.shields.io/github/v/release/jxngrx/disklens?color=B81E68&label=release" alt="Latest release"></a>
    <a href="https://github.com/jxngrx/disklens/actions/workflows/ci.yml"><img src="https://github.com/jxngrx/disklens/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
    <a href="https://github.com/jxngrx/disklens/releases"><img src="https://img.shields.io/github/downloads/jxngrx/disklens/total?color=2563EB" alt="Total downloads"></a>
    <a href="https://github.com/jxngrx/disklens/stargazers"><img src="https://img.shields.io/github/stars/jxngrx/disklens?color=F59E0B" alt="GitHub stars"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-3B1F2B" alt="macOS 14 or later">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-15803D" alt="MIT license"></a>
  </p>
  <p>
    <a href="https://github.com/jxngrx/disklens/releases/latest/download/DiskLens.dmg"><b>Download</b></a>
    &nbsp;·&nbsp; <a href="#installation">Install guide</a>
    &nbsp;·&nbsp; <a href="#features">Features</a>
    &nbsp;·&nbsp; <a href="#security">Security</a>
    &nbsp;·&nbsp; <a href="#build-from-source">Build from source</a>
    &nbsp;·&nbsp; <a href="https://disklens.jxngrx.com">Website</a>
  </p>
  <a href="https://disklens.jxngrx.com">
    <picture>
      <source srcset="docs/images/banner-dark.png" media="(prefers-color-scheme: dark)">
      <img src="docs/images/banner-light.png" alt="DiskLens: see your disk, clear the junk">
    </picture>
  </a>
</div>

---

Your Mac says the disk is full and does not say why. Usually it is app caches, old Xcode builds, forgotten simulators and a `node_modules` folder in every project you ever cloned.

DiskLens shows where the space went, labels what is safe to remove, and removes it only when you say so.

## Installation

1. Download [`DiskLens.dmg`](https://github.com/jxngrx/disklens/releases/latest/download/DiskLens.dmg).
2. Drag **DiskLens** to **Applications** and open it.
3. Optional: add DiskLens under **System Settings → Privacy & Security → Full Disk Access**, then relaunch. Without it, protected folders are not measured.

DiskLens checks for updates once a day and asks before installing one.

## Features

### Overview

<p align="center"><img src="docs/images/overview.webp" width="820" alt="Overview showing used space and totals for system junk, developer junk and project builds"></p>

- One screen for the whole disk, with the size of each kind of junk.
- **Scan Everything** measures developer files, clutter and apps in one go.
- **Clean Safe Items** offers only what is labelled Safe.
- **Everything else** lists the remaining big folders; click one to open it in the disk map.

### Disk map

<p align="center"><img src="docs/images/map.webp" width="820" alt="Treemap with each folder drawn as a box sized by the space it takes"></p>

- Every folder is a box. Click to go in, press Space on a file to preview it.
- Cleanable folders are outlined and labelled.
- Later launches open from a saved index.

### System Junk

<p align="center"><img src="docs/images/system-junk.webp" width="820" alt="System Junk list with app caches, Trash, App Support caches and app logs"></p>

- App caches and logs, including sandboxed, Electron and Chrome web caches.
- Temporary files that nothing has changed for 3 days.
- Trash, labelled Caution and left out of **Clean All**.

### Developer tools

<p align="center"><img src="docs/images/developer.webp" width="820" alt="Developer tab with project builds, Xcode DerivedData, Gradle, npm, Homebrew and simulator caches"></p>

- Xcode, simulators, Android, npm, Yarn, pnpm, CocoaPods, Homebrew, Gradle, Cargo, Go and Docker.
- Grouped by tool, as a list or as boxes.
- Uses the tool's own clean command where one exists.

### Projects

<p align="center"><img src="docs/images/projects.webp" width="820" alt="Projects tab listing each project, when it was last worked on and the folders that will be deleted"></p>

- Each project with its full path and when you last worked on it.
- Every folder that will be deleted is listed. Delete one, a whole project, or several projects at once.
- Filter to projects untouched for 30 days or more.

### Confirm before cleaning

<p align="center"><img src="docs/images/clean.webp" width="820" alt="Confirmation sheet for a node_modules folder with its path, size, label and a permanent deletion warning"></p>

> [!WARNING]
> **Cleaning is permanent.** It frees the space right away and there is no undo.

### Apps, clutter and memory

- **Apps:** uninstall an app together with the files it leaves behind.
- **Clutter:** leftovers of removed apps, identical copies and old installers. These go to the Trash, and one copy of each file always stays.
- **Memory & CPU:** the heaviest apps and processes, live, with a safe quit button.

### Everywhere else

- **Menu bar panel** with free space, a deep clean and your cleaning history.
- **Mobile** tab for simulators and emulators, shown when you have any.
- **Growth** chart of disk use over time.
- Light and dark themes.
- **Command line:** `disklens top`, `rules`, `clean --dry-run`, `projects` and `daemon --keep-free`.

> [!CAUTION]
> `disklens daemon --keep-free` deletes Safe and Rebuildable items without asking. Try it with `--dry-run` first.

## Safety labels

Only folders that match a rule can be cleaned from the lists above.

| Label | Meaning |
| --- | --- |
| **Safe** | Old or temporary files. Tools make new ones when needed. |
| **Rebuildable** | Comes back with a download or a build. |
| **Caution** | May hold something you want. Look first. Never cleaned automatically. |

| | Safe | Rebuildable | Caution |
| --- | --- | --- | --- |
| **System** | App logs, old temporary files | App caches, sandboxed and web caches, `~/.cache` | Trash |
| **Apple** | DerivedData, old iOS DeviceSupport, simulator caches | CocoaPods cache, `Pods` | Xcode Archives |
| **Android** | | Gradle caches, `build`, `.cxx` | Emulators, system images, NDKs |
| **Web and React Native** | Metro cache | npm, Yarn and pnpm caches, `node_modules`, `.next`, `dist` | |
| **Rust, Go and Dart** | | `target`, Cargo downloads, Go module cache, `.dart_tool` | |
| **Tools** | Homebrew cache | | Docker VM disk |

Every rule is in [`rules.json`](Packages/DiskLensCore/Sources/DiskLensCore/Rules/rules.json).

## Security

- **Checked twice:** a path is matched against the rules when you pick it and again right before deletion.
- **No tricks:** symlinks, `..` and `/` are refused.
- **Personal data is off limits:** the uninstaller and Clutter tab never touch keychains, SSH keys, Mail, Messages, photo libraries, crypto wallets or device backups.
- **Admin rights only for uninstalling:** macOS asks for your password when an app's files need it.

## Privacy

- No account, no analytics, no tracking.
- Scanning stays on your Mac and reads sizes, not file contents. Only the duplicate finder reads files, when you ask.
- The one network use is the update check.

## FAQ

**Can I undo a clean?**
No. Cleaning deletes for good. The Clutter tab is different: it moves files to the Trash.

**Why are some folders missing or smaller than expected?**
Turn on Full Disk Access and scan again.

**Why did deleting free less than the size shown?**
Some files share space on disk, such as APFS copies and local snapshots. Each copy is counted, but the space returns only when the last one is gone.

**Will it delete my projects' source code?**
No. It offers only build output and dependency folders such as `node_modules`, `target` and `Pods`.

## Requirements

- macOS 14 or later
- Apple silicon or Intel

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
| `App/` | SwiftUI app |
| `Packages/DiskLensCore/` | Scanner, cleanup rules, process list, live index, `disklens` CLI |
| `UITests/` | XCUITest navigation and clean flow |
| `site/` | Landing page and Sparkle appcast |
| `SPEC.md`, `plansetup.md` | Original product spec and build log |

</details>

## Contributing

A good first contribution is a cleanup rule for a tool you use: one entry in a JSON file and a small test. [CONTRIBUTING.md](CONTRIBUTING.md) walks you through it, or [suggest a rule](https://github.com/jxngrx/disklens/issues/new?template=cleanup_rule.yml).

Found a bug? [Open an issue](https://github.com/jxngrx/disklens/issues/new/choose).

## License

[MIT](LICENSE)

## Support

If DiskLens helped you, a star helps other people find it.

---

<div align="center">
  DiskLens is a product of <b>DNLabs</b>, built by <a href="https://jxngrx.com">jxngrx</a><br>
  <a href="https://jxngrx.com">Website</a> · <a href="https://x.com/jxngrx">X</a> · <a href="https://github.com/jxngrx">GitHub</a>
</div>
