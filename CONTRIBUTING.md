# Contributing to DiskLens

Thanks for helping. You do not need to know the whole app to make a useful change, and small pull requests are the easiest to review.

## Pick something

| You have | Try |
| --- | --- |
| 5 minutes | [Report a bug](https://github.com/jxngrx/disklens/issues/new?template=bug_report.yml) or [suggest a cleanup rule](https://github.com/jxngrx/disklens/issues/new?template=cleanup_rule.yml) |
| An hour | [Add a cleanup rule](#add-a-cleanup-rule) for a tool you use |
| A weekend | Open an issue with your idea first, so we can agree on it before you build it |

Rules we do not have yet: Go modules (`~/go/pkg/mod`), the Cargo registry (`~/.cargo/registry`) and the Dart pub cache (`~/.pub-cache`).

## Set up

You need macOS 14 or later and Xcode 16 or later. Fork the repo, clone your fork, then:

```sh
cd Packages/DiskLensCore && swift test
```

That is enough for scanning, rules and cleaning. The tests write a 1 GB file, so keep a few GB free.

To run the app, go back to the repo root:

```sh
brew install xcodegen
xcodegen generate
open DiskLens.xcodeproj
```

`DiskLens.xcodeproj` is generated. Edit `project.yml` and run `xcodegen generate` again.

## Where things live

| To change | Look in |
| --- | --- |
| What can be cleaned | `Packages/DiskLensCore/Sources/DiskLensCore/Rules/` |
| How files are deleted | `Packages/DiskLensCore/Sources/DiskLensCore/Cleaner/` |
| Scanning speed and sizes | `Packages/DiskLensCore/Sources/DiskLensCore/Scanner/` |
| Windows, tabs and colours | `App/` |
| The website | `site/` |

[AGENTS.md](AGENTS.md) explains the architecture in more depth.

## Add a cleanup rule

<img src="docs/images/clean.webp" width="560" alt="The confirmation sheet, showing the folder, its label and the rule's note">

A rule decides what people see on this sheet: the name, the label and the note.

1. Add an entry to [`rules.json`](Packages/DiskLensCore/Sources/DiskLensCore/Rules/rules.json). For example:

   ```json
   { "id": 19, "name": "Go module cache", "paths": ["~/go/pkg/mod"], "safety": "rebuildable", "ecosystem": "otherDev",
     "command": ["go", "clean", "-modcache"], "note": "Modules download again on the next build." }
   ```

   - Use a new `id`. Never change or reuse an old one, because saved scans refer to it.
   - The first matching rule wins, so put yours above `App caches`, `App logs` and `~/.cache`.
   - If the tool has its own clean command, use it.

2. Choose the label honestly. `safe` and `rebuildable` items can be deleted by the background cleaner without asking.

   | Label | Use it when |
   | --- | --- |
   | `safe` | Nothing is lost |
   | `rebuildable` | It comes back with a download or a build |
   | `caution` | It may hold something the user cannot get back |

3. Add a matching folder to `FakeHome` in [`CleanerTests.swift`](Packages/DiskLensCore/Tests/DiskLensCoreTests/CleanerTests.swift). Test that the rule matches it and does not match the folders next to it.

4. Run `swift test --filter RulesTests`, then the full `swift test`.

## Safety rules

DiskLens deletes people's files, so these always apply:

- Cleaning never needs root and never touches source files. Only the app uninstaller may show the macOS administrator prompt.
- Cleaning is permanent. Always show the exact path and size, and wait for the user to confirm.
- Check the rule again right before deleting. Do not trust old scan data.
- Tests may only create or delete files inside `$TMPDIR/disklens-fixtures/`.

## Open a pull request

- Say what changed and why. Add a screenshot for anything visible.
- Run `swift test`. If you changed the app, also run the UI tests (macOS asks for Automation permission the first time):

  ```sh
  xcodebuild -project DiskLens.xcodeproj -scheme DiskLens test
  ```

- Write commit messages as an instruction: "Add Gradle cache rule".
- Never commit certificates, keys or `.env` files.

GitHub runs the core tests and an app build on every pull request.
