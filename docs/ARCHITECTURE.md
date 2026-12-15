# Architecture

How the Stache codebase is organized, and the few ideas that hold it together.

---

## The basics

- **SwiftUI app for macOS 26**, in the Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` for the app target.
- **Not sandboxed, not on the Mac App Store.** A sandboxed app can't reach `~/Library/Developer`, `~/.gradle` and the other folders Stache cleans. It ships as a Developer ID-signed, notarized DMG on GitHub Releases instead (`scripts/release.sh`).
- **All logic lives in `StacheKit`**, a local Swift package. The app is a thin layer of views and view models on top, and the `stache` CLI uses the same package.
- **File-system-synchronized groups:** new files under `Stache/` are picked up by the Xcode project automatically. The project was generated once with XcodeGen, but it's maintained by hand in Xcode now; there's no `project.yml`.

## Folders

```
Stache/                  The macOS app
  App/                   StacheApp, plus a debug-only window snapshot hook
  Models/                AppModel (sidebar), CleanerModel (one page's state)
  Views/                 ContentView, CleanerView, ItemRow, CleanBar, SettingsView
StacheKit/
  Sources/StacheKit/
    Core/                Shared by every cleaner (see below)
    Cleaners/            One folder per cleaner: Xcode, Homebrew, AIAgents
  Sources/stache/        The command-line tool
  Tests/StacheKitTests/  Swift Testing suites
Config/                  xcconfig files; signing lives in git-ignored Signing.local.xcconfig
scripts/                 release.sh and its ExportOptions.plist
```

## The core idea: cleaners find, the remover removes

A **cleaner** (`Cleaner` protocol) is one sidebar page. It has:

- `categories`: the headings its items are grouped under
- `allowedRoots`: the only folders it may remove from
- `relatedApps`: apps to warn about if they're open (like Xcode)
- `scan()`: an `AsyncStream<ScanEvent>` that sends each item as soon as its size is known, plus notices like "simctl isn't installed"

A cleaner **never deletes anything itself**. Each `CleanableItem` carries a `CleanAction`:

- `.files([URL])`: moved to the Trash or deleted by `Remover`, depending on the user's setting
- `.command(executable:arguments:)`: a tool that removes the thing properly, like `xcrun simctl delete <udid>`

`Remover` checks every path with `PathGuard` before touching any of them. A path must be strictly inside one of the cleaner's allowed roots after `..` and symlinked parent folders are resolved. If any path in an item is refused, none of that item is removed. This is the one place that deletes files, so it's the place to review hardest.

## Scanning and measuring

`ScanStream.run(_:)` takes a list of `ScanSource`s (like "Derived Data" or "Simulators"), runs them all at once, and measures what they return. A source that throws becomes a notice; it doesn't stop the scan.

`DiskUsageScanner` measures folders:

- It reads each directory with **`getattrlistbulk`**, one system call per batch of entries instead of a `stat` per file. That's the same approach `du` takes, and several times faster than `FileManager`'s enumerator.
- For each file it also asks APFS for **`ATTR_CMNEXT_PRIVATESIZE`**, the blocks not shared with clones. That gives two numbers: `allocated` (size on disk) and `reclaimable` (what deleting it frees). The SwiftPM cache is a real example: 2.9 GB on disk, but only 2.0 GB is freed when it's removed.
- The private-size lookup costs extra, so each tree is walked by several threads sharing a work queue (`SharedWork`). At most four trees are measured at once (`OperationQueue`).
- Hard links are counted once.

## The app

- `AppModel` holds one `CleanerModel` per cleaner, the planned pages shown as "Coming soon", and storage state: `DiskSpace` (refreshed on launch, every 30 s, on app activation and after each clean), the Trash's size, and the running "cleaned" total (`UserDefaults` key `totalCleaned`). Every page is scanned on launch so the Overview has numbers right away.
- `OverviewView` is the home page. `StorageBar` draws the disk split into used / cleanable / purgeable / free, and `SidebarDiskMeter` is a small version pinned under the sidebar. "Cleanable" everywhere is the *reclaimable* size (after clones and hard links), so the numbers agree across pages.
- `CleanerModel` holds a page's items, selection, open categories, scan phase and last clean result.
- `CleanerView` follows DevCleaner's shape: one row per category with its total and a select-all checkbox (`Toggle(sources:)`), closed by default and opened to show items. The bottom bar (`CleanBar`) shows the selection and the result of the last clean.
- While a scan runs, `ScanProgressView` shows each category with a spinner and a running total (in the spirit of OnyX's maintenance run). The `List` is built once the scan finishes.
- The removal mode (`Trash` or `Delete`) is stored in `@AppStorage("removalMode")` and set in Settings.

### Why the list isn't streamed

Streaming rows into a macOS `List` as they're found made AppKit log "Application performed a reentrant operation in its NSTableView delegate" (the backtrace is entirely inside `NSTableRowHeightData`'s automatic row heights during SwiftUI's diff), and rows could keep stale, clipped heights. So scans show `ScanProgressView` instead, and the list is rebuilt from scratch (`listGeneration`) after each scan and clean.

## Adding a cleaner

1. Add a folder under `StacheKit/Sources/StacheKit/Cleaners/` with a type that conforms to `Cleaner`.
2. Keep `allowedRoots` as tight as possible, and only produce `.files` actions for paths inside them.
3. Prefer the tool's own cleanup command (`brew cleanup`, `npm cache clean`) as a `.command` action when one exists.
4. Make its home folder and any tool calls injectable, like `XcodeCleaner(home:simulators:)`, and test it against a `TestFolder`. Include a test that every `.files` path passes `PathGuard`, like `everyFileItemIsInsideAnAllowedRoot`.
5. Add it to `Cleaners.all()` and remove its entry from `AppModel.planned`.

## Cleaners so far

| Cleaner | Finds | Removes with |
|---|---|---|
| `XcodeCleaner` | Derived data, simulators, runtimes, device support, archives, caches | Files; `xcrun simctl delete` / `simctl runtime delete` |
| `HomebrewCleaner` | Download cache, old kegs, unneeded dependencies, installed formulae and casks | Files (cache); `brew cleanup`, `brew uninstall` |
| `ProjectsCleaner` | Build folders (`node_modules`, `target`, `.build`, `.venv`, …) inside the user's code folders | Files |
| `AIAgentsCleaner` | Claude Code and Codex conversations, T3 Code worktrees and scratch folders, agent caches and logs, Electron app caches, local models | Files; `git worktree remove` (refuses dirty worktrees) |

Two rules worth knowing in `AIAgentsCleaner`:
- **Claude Code memory is never removed.** A project folder in `~/.claude/projects` holds session transcripts (`<uuid>.jsonl`, `<uuid>/`) and a `memory/` folder. Only the session files are listed for removal (see `conversationsNeverIncludeMemory`).
- **Electron caches keep sign-ins.** Only Chromium cache folders (`Cache`, `Code Cache`, `GPUCache`, …) are removed, never cookies, local storage or IndexedDB.

`ProjectsCleaner` walks the code folders with `readdir` (using `d_type`, so no stat per entry) up to 12 levels deep. It doesn't descend into a folder it matched, hidden folders, bundles or `Library`. Each `ArtifactRule` pairs a folder name with a marker file that must sit beside it, so a stray `build` folder isn't touched. The folders searched come from `ProjectFolders`: the user's list in Settings (stored in the `com.joeyscarim.stache.shared` defaults suite, so the CLI sees it too), or common names found in the home folder.

`brew` runs with `HOMEBREW_NO_AUTO_UPDATE=1`, and scans use `brew info --json=v2 --installed` (under a second) instead of `brew cleanup --dry-run` (over ten).

## Checking the UI from the command line

Debug builds save a picture of the window and quit when launched with `STACHE_SNAPSHOT`:

```sh
STACHE_SNAPSHOT=/tmp/stache.png build/DerivedData/Build/Products/Debug/Stache.app/Contents/MacOS/Stache
```

Add `STACHE_SNAPSHOT_PAGE=<cleaner id>` to open a page, and `STACHE_SNAPSHOT_SELECT=all`, `expand` or `all,expand` to select everything or open every category first. Use `STACHE_SNAPSHOT_DELAY=<seconds>` (default 4) for pages that take longer to scan, such as Projects. Glass effects (the sidebar, the bar's edge blur) don't show up in these pictures.
