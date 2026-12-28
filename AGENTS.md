# AGENTS.md

DiskLens: native macOS 14+ app (Swift 6, SwiftUI) that maps the disk as a treemap and
cleans developer junk. All six build phases in `SPEC.md` are done; work is now maintenance
and features. This code deletes user files, so read "Deletion safety" before touching it.

## Commands

Run from the repo root.

```sh
# Core library + CLI (no Xcode project needed)
cd Packages/DiskLensCore && swift build && swift test
swift test --filter RulesTests          # one suite
swift run disklens                      # CLI; no arguments scans / read-only

# App
xcodebuild -project DiskLens.xcodeproj -scheme DiskLens -derivedDataPath build/dd build
xcodebuild -project DiskLens.xcodeproj -scheme DiskLens -derivedDataPath build/dd test   # UI tests

# After editing project.yml, or adding, moving or removing files in App/ or UITests/
xcodegen generate                       # brew install xcodegen
```

- `DiskLens.xcodeproj` and `App/Info.plist` are generated from `project.yml` but committed.
  Edit `project.yml`, never the generated files.
- UI tests open windows and need macOS Automation permission. CI runs only the core tests
  and an unsigned Release build, so run UI tests locally for UI changes.
- `swift test` writes a 1 GB fixture file and a 1M-node index; it needs a few GB free.

## Layout

| Path | Contents |
| --- | --- |
| `Packages/DiskLensCore/Sources/DiskLensCore/` | All scan, size, rule and clean logic; no UI |
| `.../Scanner/` | `DirectoryReader` (`getattrlistbulk`), `DiskScanner` + priority queue, `Fixtures` |
| `.../Tree/` | `TreeStore` (single source of truth), `Snapshot` (binary index) |
| `.../Watcher/` | `FSWatcher`, `ChangeCoalescer`, `LiveIndex` (snapshot + scan + FSEvents) |
| `.../Rules/` | `rules.json`, `RuleSet.match`, project detection |
| `.../Cleaner/` | `Cleaner`, `CommandRunner`, `Quarantine`, `KeepFreePolicy`, `History`, `MobilePack` |
| `.../Activity/` | `Processes`: running apps and processes, memory and CPU, safe quit |
| `.../Apps/` | Installed apps, leftovers, `Uninstaller` |
| `.../Clutter/` | `Protect` (personal data nothing may remove), `Clutter`: leftovers of removed apps, duplicates, installers |
| `.../Layout/` | Squarified treemap and hit testing (here so `swift test` covers it) |
| `Packages/DiskLensCore/Sources/disklens/main.swift` | CLI, hand-parsed arguments |
| `App/AppModel.swift` | `@MainActor @Observable` state behind every view |
| `App/Theme.swift` | Light and dark colours and shared controls; `site/style.css` uses the same palette |
| `App/DebugModes.swift` | `-benchmark` and `-selftest` launch modes |
| `UITests/` | XCUITest, fixture folders only |
| `site/` | Landing page and Sparkle appcast (GitHub Pages) |

## Deletion safety

- **Cleaning is permanent.** `Cleaner.execute` calls `removeItem`; it does not quarantine.
  `Quarantine` still exists for listing, restoring and purging, but nothing in the app or CLI
  adds items to it.
- **Dry run deletes nothing.** `CommandRunner(dryRun: true)`, `DISKLENS_DRY_RUN=1`, `-dryRun YES`
  and `disklens clean --dry-run` make `Cleaner.execute` log and return. App uninstall and
  Move to Trash do not go through it.
- `disklens daemon --keep-free` without `--dry-run` deletes Safe and Rebuildable matches
  unattended. Never run it on a real disk while developing.
- `RuleSet.match` is the gate for cleaning. It re-reads the file system and refuses symlinks,
  `..` and `/`. `execute` matches again right before acting. Keep both checks, and never
  trust the tree's `ruleID` as permission to delete.
- `Uninstaller.isAllowed` is the separate gate for app removal. Paths that fail on permissions
  go to one admin prompt running `rm -rf` as root, so any loosening of it is high risk.
- `Protect.reason` refuses keys, mail, photo libraries, wallets and backups for both `Uninstaller` and
  `Clutter.trash`. Rule cleaning does not use it; `RuleSet.match` is its gate.
- `Clutter.trash` moves to the Trash and hashes duplicates again first, so one identical copy always
  stays. Never pre-select anything on that tab.
- `Processes.stop` signals a pid only if its start time still matches. Keep macOS processes and
  DiskLens itself out of `quittable`.
- Caution rules must never be cleaned automatically.
- Tests may create or delete only inside `$TMPDIR/disklens-fixtures/`. Use
  `Fixtures.makeRoot` / `Fixtures.remove`, and inject `home`, `tmpDir`, `androidHome` and the
  quarantine root.

## Architecture rules

- Data flows one way: scanner and watcher write `TreeStore`, the UI polls `TreeStore.version`
  at 10 Hz while scanning. Do not add per-node notifications.
- `TreeStore` is parallel arrays indexed by `Int32`, behind one `NSLock`. Methods without
  `public` generally assume the lock is held; the lock is not recursive.
- Sizes are allocated bytes, not logical. Hard links count once per (device, inode).
  Never read file contents while scanning: it downloads iCloud placeholders.
  Only `Clutter.duplicates` reads files, on request, and it skips dataless ones.
- Scanning `/` allows two device ids because `/Users` and others are firmlinks into the Data
  volume. Keep `ScanOptions.startupVolume` skip paths or data is counted twice.
- The app does **not** watch FSEvents (`index.start(watch: false)`), to avoid memory churn.
  `LiveIndex.catchUp` replays what changed since the last sync, at launch and when the app comes to
  the front; user actions and the Refresh button update it too. Only the CLI daemon stays live.
- The event id saved in a snapshot is the point the tree is known to match, never just "now".
- Changing the `Snapshot` record layout requires bumping `Snapshot.version`.
- The treemap is one SwiftUI `Canvas`, not a view per box.

## Adding a cleanup rule

1. Add it to `Rules/rules.json` with a new unique `id`. IDs are stored in snapshots and
   quarantine manifests, so never renumber or reuse them.
2. Mind the order: the first matching rule in the file wins. Specific paths must come before
   the broad `App caches`, `App logs` and `~/.cache` rules.
3. Set `safety` honestly: `safe` and `rebuildable` can be deleted unattended by the daemon.
   Prefer the tool's own `command` when one exists.
4. Add a fixture to `FakeHome` in `CleanerTests.swift`, plus assertions that it matches and
   that its neighbours do not. `nothingOutsideRulesIsCleanable` must still pass.

## Conventions

- Swift 6 strict concurrency for app and core; UI tests compile in Swift 5 mode.
- Core tests use Swift Testing (`@Test`, `#expect`), UI tests use XCTest.
- `// ponytail:` comments mark deliberate shortcuts and their limits. Keep them accurate.
- No new dependencies without a strong reason; Sparkle is the only one.
- UI tests find elements by `accessibilityIdentifier`; do not rename one without its test.
- Imperative commit messages. Never commit certificates, keys, `.env` or `releasecreds/`.

## Releasing

Pushing a `v*` tag publishes a public, signed release and appcast (`release.yml`).
Never tag or push without being asked. The secrets it needs are listed at the top of `release.yml`.

## Known drift

When docs and code disagree, the code wins.

- `SPEC.md`, `plansetup.md` and some CLI help still describe quarantine and undo for cleans.
  The Quarantine tab only lists items left by old versions.
- `plansetup.md` is a historical log: useful for why decisions were made, not current status.
