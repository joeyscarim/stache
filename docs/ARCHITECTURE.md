# Architecture

How the Stache codebase is organized, and the few ideas that hold it together.

---

## The basics

- **SwiftUI app for macOS 26**, in the Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` for the app target.
- **Not sandboxed, not on the Mac App Store.** A sandboxed app can't reach `~/Library/Developer`, `~/.gradle` and the other folders Stache cleans. It ships as a Developer ID-signed, notarized DMG on GitHub Releases instead (`scripts/release.sh`).
- **All logic lives in `StacheKit`**, a local Swift package. The app is a thin layer of views and view models on top, and the `stache` CLI uses the same package.
- **The CLI ships inside the app.** The `StacheCLI` Xcode target compiles `StacheKit/Sources/stache` (the same sources as the package's `stache` product) and the app embeds it at `Contents/Helpers/stache`, signed on copy. `CommandLineTool` installs it as a symlink at `/usr/local/bin/stache`, through an administrator `osascript` when that folder isn't writable, and never replaces a `stache` that isn't a link to some copy of Stache. It refuses to install while the app runs from a disk image or a translocated copy (an app opened from Downloads runs from a temporary folder), since the link would break. Messages about permissions name `PermissionHolder.name`: Stache in the app, and the terminal app for the CLI, because macOS checks Full Disk Access and App Management against the terminal a command runs in. The target is named `StacheCLI` rather than `stache` because build folders are named after targets, and `stache.build` would collide with `Stache.build` on a case-insensitive disk.
- **The CLI cleans through the same `Remover`** as the app, so `PathGuard` checks every path either way. Only `stache maintenance run` changes anything: it lists what it will do and asks first, skips items with a `disabledReason`, and leaves out commands that need an administrator password (`CleanAction.needsAdministrator`) unless given `--admin`. It reads the app's removal mode and cleaned total from the `com.joeyscarim.stache` defaults suite.
- **File-system-synchronized groups:** new files under `Stache/` are picked up by the Xcode project automatically. The project was generated once with XcodeGen, but it's maintained by hand in Xcode now; there's no `project.yml`.

## Folders

```
Stache/                  The macOS app
  App/                   StacheApp, plus a debug-only window snapshot hook
  Models/                AppModel (sidebar), CleanerModel (one page's state)
  Views/                 ContentView, CleanerView, ItemRow, CleanBar, SettingsView
StacheIcons/             The icons to choose from in Settings › App Icon, built into the app and the plug-in
StacheDockTile/          The Dock tile plug-in, which keeps the chosen icon in the Dock
StacheKit/
  Sources/StacheKit/
    Core/                Shared by every cleaner (see below)
    Cleaners/            One folder per cleaner: Xcode, Android, Homebrew, Projects, PackageCaches, AIAgents, Maintenance, Uninstaller (App Leftovers, and All Apps' apps)
    AppUpdates/          Finds Sparkle apps, reads their appcasts, compares versions like Sparkle; asks the App Store and brew what's newer
  Sources/stache/        The command-line tool: help, storage, overview, scan, updates, maintenance run
  Tests/StacheKitTests/  Swift Testing suites
Config/                  xcconfig files (signing lives in git-ignored Signing.local.xcconfig), and keys added to the app's Info.plist
scripts/                 release.sh and its ExportOptions.plist
```

## The core idea: cleaners find, the remover removes

A **cleaner** (`Cleaner` protocol) is one sidebar page. It has:

- `categories`: the headings its items are grouped under
- `allowedRoots`: the only folders it may remove from
- `relatedApps`: apps to warn about if they're open (like Xcode)
- `claimedPaths`: what it lists from shared folders like `~/Library/Caches`, so the Maintenance page leaves those out (defaults to none)
- `scan()`: an `AsyncStream<ScanEvent>` that sends each item as soon as its size is known, plus notices like "simctl isn't installed"

A `CleanCategory` with `countsAsCleanable: false` (installed apps, Maintenance's upkeep tasks) is shown on its page but left out of the cleanable totals on the Overview and in the sidebar.

An item with `isTask: true` is a job to run, not something to remove, like rebuilding the Launch Services database. Its `.command` action runs it, it has no size, it stays listed after it runs, and "Select All" skips it. The clean button reads "Run" when only tasks are selected. A task that needs root runs through `osascript … with administrator privileges`, so macOS asks for the password.

A cleaner **never deletes anything itself**. Each `CleanableItem` carries a `CleanAction`:

- `.files([URL])`: moved to the Trash or deleted by `Remover`, depending on the user's setting
- `.command(executable:arguments:)`: a tool that removes the thing properly, like `xcrun simctl delete <udid>`

`Remover` checks every path with `PathGuard` before touching any of them. A path must be strictly inside one of the cleaner's allowed roots after `..` and symlinked parent folders are resolved. If any path in an item is refused, none of that item is removed. This is the one place that deletes files, so it's the place to review hardest.

## Scanning and measuring

`ScanStream.run(_:)` takes a list of `ScanSource`s (like "Derived Data" or "Simulators"), runs them all at once, and measures what they return. A source that throws becomes a notice; it doesn't stop the scan. A source made with `ScanSource(_:findings:)` can send its own notices too, like a missing permission.

`DiskUsageScanner` measures folders:

- It reads each directory with **`getattrlistbulk`**, one system call per batch of entries instead of a `stat` per file. That's the same approach `du` takes, and several times faster than `FileManager`'s enumerator.
- For each file it also asks APFS for **`ATTR_CMNEXT_PRIVATESIZE`**, the blocks not shared with clones. That gives two numbers: `allocated` (size on disk) and `reclaimable` (what deleting it frees). The SwiftPM cache is a real example: 2.9 GB on disk, but only 2.0 GB is freed when it's removed.
- The private-size lookup costs extra, so each tree is walked by several threads sharing a work queue (`SharedWork`). At most four trees are measured at once (`OperationQueue`).
- Hard links are counted once.

## The app

- `AppModel` holds one `CleanerModel` per cleaner, the planned pages shown as "Coming soon", and storage state: `DiskSpace` (refreshed on launch, every 30 s, on app activation and after each clean), the Trash's size, and the running "cleaned" total (`UserDefaults` key `totalCleaned`). Every page is scanned on launch so the Overview has numbers right away.
- `OverviewView` is the home page. `StorageBar` draws the disk split into used / cleanable / purgeable / free, and `SidebarDiskMeter` is a small version pinned under the sidebar. "Cleanable" everywhere is the *reclaimable* size (after clones and hard links), so the numbers agree across pages.
- `CleanerModel` holds a page's items, selection, open categories, scan phase and last clean result.
- `CleanerView` follows DevCleaner's shape: one row per category with its total and a select-all checkbox (`Toggle(sources:)`), closed by default and opened to show items. Every category is shown, even with nothing found (dimmed, "Nothing found"), so each page shows everything it checks. The bottom bar (`CleanBar`) shows the selection and the result of the last clean. A page can put its own sections above the categories, which then sit under a Storage heading: the Homebrew page puts its updates there (`HomebrewUpdatesSection`), folded behind Show Updates when there are more than five.
- While a scan runs, `ScanProgressView` shows each category with a spinner and a running total (in the spirit of OnyX's maintenance run). The `List` is built once the scan finishes.
- The removal mode (`Trash` or `Delete`) is stored in `@AppStorage("removalMode")` and set in Settings.
- Cleaning opens `ReviewSheet`: each selected item, opening to its files (measured one by one as it opens) or its command (`CleanAction.commandLine`). Unticked files are passed to `CleanerModel.cleanSelected(mode:keeping:sizes:)`, which uses `CleanableItem.splitting(keeping:sizes:)` to remove the rest and leave the kept files listed as a smaller item with the same ID.
- Themes live in `AppTheme` (the accent, and a "Purgeable" color that stays distinct from it) and `AppAppearance` (System, Light, Dark), stored as `appTheme` and `appAppearance`. `.themed()` on each scene sets `.tint`, the `\.appTheme` environment value and `NSApp.appearance`. Views use `.tint` or `theme.accent`, never a fixed blue, so every theme reaches them. To check one in a snapshot without changing your settings, pass it as an argument: `Stache -appTheme forest -appAppearance light`.

### The app icon

Settings › App Icon offers the icons in `MacAppIcon` (`StacheIcons/`): Classic, the app's own, and Forest, Ember and Violet, the stache alone in three tiers of a theme's colour, like Unibrow's icons of the same names. It works the way Unibrow's does. macOS has no way for an app to change the icon Finder shows, so the choice lives in the Dock, in two halves:

- **While the app is open**, `DockIconController` draws the icon on the app's own Dock tile (`NSApp.applicationIconImage`). The choice is saved as `macAppIcon`.
- **While it's closed**, the Dock draws the tile and asks the Dock tile plug-in how (`DockTilePlugIn` in `StacheDockTile/`, built into `Contents/PlugIns` and named by `NSDockTilePlugIn` in `Config/Stache-Info.plist`). The Dock loads it into a helper of its own when Stache's tile appears, at login for one kept in the Dock.

The two are separate programs, so they talk through distributed notifications that carry nothing but an icon's name (`DockIconMessages`): the app says which icon is chosen whenever that changes and each time it starts, and the plug-in asks when the Dock loads it. The plug-in remembers the name in a settings file of its own (`com.joeyscarim.stache.DockTile`), which is what it reads at login, before the app has run.

Finder and Spotlight always show Classic. `python3 scripts/app-icon.py choices` draws the other pictures; to offer another, add it to `LOGOS` there and a case to `MacAppIcon`.

### Why the list isn't streamed

Streaming rows into a macOS `List` as they're found made AppKit log "Application performed a reentrant operation in its NSTableView delegate" (the backtrace is entirely inside `NSTableRowHeightData`'s automatic row heights during SwiftUI's diff), and rows could keep stale, clipped heights. So scans show `ScanProgressView` instead, and the list is rebuilt from scratch (`listGeneration`) after each scan and clean.

## Adding a cleaner

1. Add a folder under `StacheKit/Sources/StacheKit/Cleaners/` with a type that conforms to `Cleaner`.
2. Keep `allowedRoots` as tight as possible, and only produce `.files` actions for paths inside them.
3. Prefer the tool's own cleanup command (`brew cleanup`, `npm cache clean`) as a `.command` action when one exists.
4. Make its home folder and any tool calls injectable, like `XcodeCleaner(home:simulators:)`, and test it against a `TestFolder`. Include a test that every `.files` path passes `PathGuard`, like `everyFileItemIsInsideAnAllowedRoot`.
5. If it lists anything in `~/Library/Caches` or `~/Library/Logs`, return those paths from `claimedPaths` so the Maintenance page doesn't list them too.
6. Add it to `Cleaners.all()`, remove its entry from `AppModel.planned`, and update its card in `Roadmap.sections` (`RoadmapView.swift`).

## Cleaners so far

| Cleaner | Finds | Removes with |
|---|---|---|
| `XcodeCleaner` | Derived data, simulators, runtimes, device support, archives, caches | Files; `xcrun simctl delete` / `simctl runtime delete` |
| `AndroidCleaner` | Emulators, system images, SDK packages, Gradle caches and downloads, Android Studio caches and old versions | Files |
| `HomebrewCleaner` | Download cache, old kegs, unneeded dependencies, installed formulae and casks | Files (cache); `brew cleanup`, `brew uninstall` |
| `ProjectsCleaner` | Build folders (`node_modules`, `target`, `.build`, `.venv`, …) inside the user's code folders | Files |
| `PackageCachesCleaner` | npm, pnpm, Yarn, Bun, Deno, pip, uv, Poetry, Cargo, Go, Maven, Composer and other caches; Playwright and Cypress browsers; Docker | Files; `go clean -modcache`, `pnpm store prune`, `docker … prune` |
| `MaintenanceCleaner` | App, browser and system caches and logs no other page lists, user and system crash reports, old system logs, the Trash, Time Machine local snapshots, upkeep tasks | Files; `rm` as root, Finder (`empty trash`), `tmutil`, `lsregister`, `qlmanage`, `atsutil`, `diskutil`, `dscacheutil`, `mdutil` |
| `UninstallerCleaner` | `.leftovers` (the App Leftovers page): files from deleted apps. `.apps` (no page, behind All Apps): installed apps with their support files in `~/Library` | Files |
| `AIAgentsCleaner` | Claude Code and Codex conversations, T3 Code worktrees and scratch folders, agent caches and logs, Electron app caches, local models | Files; `git worktree remove` (refuses dirty worktrees) |

Two rules worth knowing in `AIAgentsCleaner`:
- **Claude Code memory is never removed.** A project folder in `~/.claude/projects` holds session transcripts (`<uuid>.jsonl`, `<uuid>/`) and a `memory/` folder. Only the session files are listed for removal (see `conversationsNeverIncludeMemory`).
- **Electron caches keep sign-ins.** Only Chromium cache folders (`Cache`, `Code Cache`, `GPUCache`, …) are removed, never cookies, local storage or IndexedDB.

Two rules worth knowing in `AndroidCleaner`:
- **Running things are checked with `ps`.** A running emulator (`qemu-system-* -avd <name>`) can't be selected, and Gradle items get a "Gradle running" badge while a Gradle daemon is up (`AndroidProcesses`).
- **Only old Android Studio versions are removed whole.** Each version keeps `AndroidStudio<version>` folders in Caches, Application Support and Logs. The newest per channel (stable, Preview) only has its caches (`studioCacheEntries`) and logs listed; its settings, plugins and `LocalHistory` are kept.

`UninstallerCleaner` runs in parts. `Cleaners.all()` has `.leftovers`, the App Leftovers page. `AppModel.appsCleaner` runs `.apps`, which measures each installed app and what removing it takes, for All Apps; it isn't in `Cleaners.all()`, so it has no page, isn't on the Overview and isn't a `stache` command. Tests use `.both`. How it decides what belongs to what:
- **By bundle ID, longest match wins.** Each file in the `~/Library` folders it knows (`Preferences`, `Caches`, `Containers`, `Saved Application State`, …) is named after a bundle ID. `owner(of:installed:)` gives it to the installed app with the longest ID that equals it or is a dot-separated prefix of it, so `com.example.Chrome.canary` files never go with `com.example.Chrome`.
- **Installed means anywhere Spotlight sees an app** (`mdfind`), not just the Applications folders. Without Spotlight, no leftovers are listed.
- **Leftovers need evidence of an app** (`showsAnApp`): a container, saved window state, scripts folder, or AppKit window keys in its preferences. Apple's IDs are skipped.
- **macOS protections are checked, not fought.** An app bundle that `access(W_OK)` says can't be moved is shown disabled: root-owned ones are removed in Finder, others need App Management access. Containers are only included with Full Disk Access (probed by reading `~/.Trash`), so without it a scan only lists container names and never reads inside other apps' containers. The app bundle is always first in an item's files, so if macOS refuses it, nothing else is touched.

Root-owned files in `MaintenanceCleaner`:
- **Rotated system logs** (`/private/var/log/*.N.gz|bz2`) are removed with one `rm -rf` run as root through `Shell.administratorArguments`. `administratorRemove` builds it: every path must pass a `PathGuard` for its folder, and names with quotes or backslashes are left out, so the shell command needs no escaping.
- **System crash reports** (`/Library/Logs/DiagnosticReports`) are plain `.files` when the folder is writable, which it is for admins (group `_analyticsusers`), and `rm` as root otherwise. Only files are removed, never the folders macOS keeps there.
- **The Trash** is emptied by Finder (`osascript -e 'tell application "Finder" to empty trash'`), so it works without Full Disk Access. That needs the `com.apple.security.automation.apple-events` entitlement (`Stache/Stache.entitlements`, required under the hardened runtime) and `NSAppleEventsUsageDescription`. The Overview's Empty Trash deletes `~/.Trash` directly instead, and needs Full Disk Access.
- **Local snapshots** come from `tmutil listlocalsnapshots /` and are deleted with `tmutil deletelocalsnapshots /` as root. macOS doesn't report their size.

`CleanableItem.isOlderVersion` marks an item that has a newer version of the same thing on disk (device support per platform, SDK packages per kind, Gradle wrapper versions, old Android Studio versions, old Homebrew kegs, pnpm stores, Playwright revisions, Cypress versions). **Select → Older Versions, Keep Newest** picks them.

`CleanableItem.group` gathers items of one category under a row that opens like a folder, with one checkbox for all of them. The npx packages in `~/.npm/_npx` use it: each hash-named folder is listed by the package its `package.json` names. So does a pnpm store with more than one row: its layout versions, and "Unused pnpm packages" (`pnpm store prune`, offered when a link in the store's `projects` folder leads to a deleted project). On the Projects page, an Xcode `build` folder holding more than one folder is split the same way, since build scripts often keep one DerivedData per kind of build (`build/sim`, `build/device`, `build/unit`), each with its own copy of the Swift packages. Each part is dated by its last build (`Logs/Build`), so "Recently used" marks only the one being built.

How `MaintenanceCleaner` avoids listing things twice:
- **Other pages' paths are skipped.** `Cleaners.all()` passes it every other cleaner's `claimedPaths` (read at scan time), plus what App Leftovers lists (`UninstallerCleaner.leftoverFiles()`). A folder that holds a claimed path is opened and its other entries listed instead, so `Caches/Google` gives Chrome to Browser Caches and leaves Android Studio's folders to the Android page.
- **Caches are sorted by name.** `com.apple.*` and a short list of Apple services go to System Caches, known browser folders to Browser Caches, everything else to App Caches, titled with the app Spotlight finds for its bundle ID. Running apps (from `ps`, mapped to bundle IDs through each `.app`'s Info.plist) can't be selected.

`AppUpdates` (not a cleaner) backs Sparkle updates on All Apps and `stache updates`:
- **Sparkle apps are found by their bundle**: `Contents/Frameworks/Sparkle.framework` or an `SUFeedURL` in Info.plist, in the application folders and one folder down. Mac App Store copies (`_MASReceipt`) and Setapp copies (`-setapp` IDs) are left out, since their store updates them. The feed is the app's saved `SUFeedURL` preference if it has one (Sparkle prefers it), else Info.plist's, with stray quotes trimmed. Apps that set their feed in code can't be checked, and say so.
- **Checking only reads, and doesn't use Sparkle.** Running Sparkle against another app records the check in that app's preferences (`SULastCheckTime`, even when the check fails), which moves the app's own update schedule. So Stache downloads each appcast itself (ephemeral `URLSession`, https only, the User-Agent the app's own updater sends, 8 at a time), parses it with `Appcast` and compares with `SparkleVersion`, a port of Sparkle's `SUStandardVersionComparator`. It picks what Sparkle would: the newest item on the default channel that runs on this Mac (`sparkle:os`, minimum and maximum system version, `arm64` hardware requirement), skipping `sparkle:deltas`, compared by `sparkle:version` against the app's `CFBundleVersion`. Phased rollouts are ignored, as Sparkle does for checks the user starts. The Stable / Beta choice in Settings › General (`ReleaseChannel`, saved as `appUpdatesChannel`; `stache updates --beta`) adds the channels apps use for betas (`beta`, `rc`, `preview`, `prerelease`, `pre-release`, case ignored), not `alpha`, `nightly` or `dev`.
- **Installing uses Sparkle**, embedded in the app only (the `stache` command doesn't link it). `SparkleInstaller` runs `SPUUpdater(hostBundle:applicationBundle:)` on the other app's bundle with its own user driver, which answers Sparkle's questions and reports progress. Sparkle checks the download against the app's EdDSA key (or legacy DSA key, which Sparkle still allows when updating another bundle) and code signature, quits the app if it's open (All Apps asks first), replaces it, and opens it again only if it was open (`updaterShouldRelaunchApplication`). `bestValidUpdate` returns the release All Apps showed, so that's what gets installed, and `allowedChannels` allows that release's channel when it's a beta. Updates run one at a time. An install does leave the new `SULastCheckTime` in the app's preferences, which is accurate by then.

`AppStoreUpdates` (not a cleaner) backs App Store updates on All Apps, and the App Store part of `stache updates`:

- **App Store apps are found by their receipt** (`Contents/_MASReceipt/receipt`) in the same folders as Sparkle apps. The store ID comes from Spotlight (`kMDItemAppStoreAdamID`); without it the app is looked up by bundle ID.
- **Checking asks the public lookup service**, `itunes.apple.com/lookup?id=…` (or `bundleId=…`), 50 apps to a request, in the store for the Mac's region and then the US store for anything it didn't list. Its `version` is compared with the installed `CFBundleShortVersionString` using `SparkleVersion`. A newer version whose `minimumOsVersion` is above this macOS is shown as needing a newer macOS, since the App Store won't offer it; iPhone and iPad apps (`kind` `software`) have an iOS minimum, so theirs isn't compared. The service can lag the App Store by a few hours.
- **Updating happens in the App Store app.** Installing App Store updates from another app needs private frameworks (what broke `mas upgrade`), so Update opens the app's page (`macappstore://apps.apple.com/app/id…`) and Update All opens the Updates page (`macappstore://showUpdatesPage`). When Stache becomes active again it rereads installed versions, without asking the App Store, and marks apps that caught up as Updated.

`HomebrewUpdates` (not a cleaner) backs the Updates section at the top of the Homebrew page, Homebrew's part of All Apps, and the Homebrew part of `stache updates`:

- **Apps go to All Apps.** Outdated casks with an app on disk are updated there, with every other app; the Homebrew page shows a row pointing to them, and its Update All leaves them out. The Homebrew page keeps command-line tools and casks without an app, like `zulu@17` or `gcloud-cli`. `stache updates` still lists both.

- **Checking asks Homebrew.** The Homebrew page (and All Apps) runs `brew update`, then `brew outdated --json=v2`, so the list is Homebrew's own answer, and `brew info --json=v2` on what's outdated for names, descriptions, apps and installers. `stache updates` skips `brew update` (it changes nothing) and says its list is as of Homebrew's last update. Casks that update themselves (`auto_updates`) aren't listed, as `brew outdated` leaves them out without `--greedy`; they're on All Apps, through Sparkle. Casks whose app was deleted, or whose app is already at the new version (it updated itself), are dropped as stale.
- **Tools you installed are listed; their dependencies are counted.** A formula not `installed_on_request` is only noted under the tools ("N tools other tools need also have updates"). Updating a tool updates what it needs, and Update All upgrades the remaining dependencies together at the end.
- **Upgrading runs `brew upgrade --formula|--cask <name>`**, one at a time, with `HOMEBREW_NO_AUTO_UPDATE` since the check just updated. An open app is quit first (All Apps asks) and opened again after. Casks with a `pkg` or `installer` artifact need `sudo`, which can't ask for a password without a terminal, so those rows say so and offer Copy Command instead of Update; an upgrade that fails on `sudo` turns into the same. Pinned formulae show as pinned, with the `brew unpin` command. When the last queued upgrade finishes, the Homebrew page scans again, since upgrades change versions and leave old ones to clean up.

The All Apps page (`AllAppsView`, app only) joins the above: every app's updates, whichever checker knows it, and every installed app. It adds no state of its own:

- **Apps are listed first, measured later.** `UninstallerCleaner.installedApps()` reads only Info.plists, so the list shows straight away, with Spotlight's last-used date. Sizes and what removing takes come from the apps scan (`UninstallerCleaner(.apps)`) as it measures each app; until then the row shows a spinner and can't be uninstalled. Everything is matched by the app's path.
- **Updates come from whichever checker knows the app.** An app from a cask updates with `brew upgrade --cask` even when it has a Sparkle feed, so Homebrew's record stays right; casks that update themselves (`auto_updates`) aren't in `brew outdated`, so Sparkle handles those. Casks come from `HomebrewUpdates.caskApps()` (`brew info --json=v2 --installed --cask`, by the app's target path).
- **Uninstalling runs the apps cleaner**, with the review sheet, selecting just the apps being removed. An app from a cask is then `brew uninstall --cask`ed, so `brew list` and `brew upgrade` forget it: brew skips an app that's already gone and runs the cask's other uninstall steps. Not `--zap`, since Stache removed the app's files itself. If the app was kept in the review sheet, the cask is left alone.
- **Casks whose app is gone are listed too.** An app deleted in Finder leaves its cask installed as far as Homebrew knows, so `brew upgrade` keeps trying to update it. All Apps shows a row for these, with Remove from Homebrew, and the Homebrew page lists them under Deleted Apps.

`AppleIntelligence` (not a cleaner) backs the Apple Intelligence page:
- **Model sizes come from macOS's private asset service**, read-only: `UAFAssetSetManager generateInformationWithError:` in `UnifiedAssetFramework`, loaded with `dlopen` and called through the Objective-C runtime, so a macOS that drops it just gets "macOS didn't say". The mapping comes from pared and RemoveMacAI (both MIT). Nothing is deleted: the models are under SIP.
- **Model versions come from the asset specifier.** `com.apple.fm.code.generate_small_v2.base` is version 2 of `…generate_small`. Files of one version (base, tokenizer) are summed. A group lists versions only when a model has two or more and each is at least 50 MB: small numbered prompt files like `photos_memories_global_traits_v2` and `_v3` are used side by side and aren't leftovers.
- **Menu and button switches are feature-flag overrides.** `FeatureFlag` writes `<domain>.plist` in `/Library/Preferences/FeatureFlags/Domain` (`IntelligenceFlow › Campo` for "Ask Siri", `WritingTools › LightweightUI_macOS` for the floating buttons) through `Shell.administratorArguments`, which runs `osascript … with administrator privileges`. A switch is only shown when `/System/Library/FeatureFlags/Domain` lists the flag on the running macOS. Changes take effect after a restart.

Notes on `PackageCachesCleaner`:
- **Each cache's parent folder is an allowed root**, computed from the list of places, so a cache can't lead a removal anywhere else.
- **Tools are found without PATH.** Apps opened from the Dock don't get the shell's PATH, so `Executables.find` looks in Homebrew, `/usr/local/bin` and each tool's usual folders. Docker's `system df` runs with a 15-second timeout (`Shell.run(_:_:timeout:)`) so a stuck daemon can't hang the scan.

`ProjectsCleaner` walks the code folders with `readdir` (using `d_type`, so no stat per entry) up to 12 levels deep. It doesn't descend into a folder it matched, hidden folders, bundles or `Library`. Each `ArtifactRule` pairs a folder name with a marker file that must sit beside it, so a stray `build` folder isn't touched. The folders searched come from `ProjectFolders`: the user's list in Settings (stored in the `com.joeyscarim.stache.shared` defaults suite, so the CLI sees it too), or common names found in the home folder.

`brew` runs with `HOMEBREW_NO_AUTO_UPDATE=1`, and scans use `brew info --json=v2 --installed` (under a second) instead of `brew cleanup --dry-run` (over ten).

## Checking the UI from the command line

Debug builds save a picture of the window and quit when launched with `STACHE_SNAPSHOT`:

```sh
STACHE_SNAPSHOT=/tmp/stache.png build/DerivedData/Build/Products/Debug/Stache.app/Contents/MacOS/Stache
```

Add `STACHE_SNAPSHOT_PAGE=<cleaner id>` to open a page, and `STACHE_SNAPSHOT_SELECT=all`, `older`, `first` (the first item), `expand`, `review`, `check` (All Apps or the Homebrew page checks for updates; `STACHE_SNAPSHOT_CHECK_WAIT=<seconds>`, default 5, waits longer for it) or a mix like `older,expand` to select everything or every older version, open every category first, or open the review sheet (which is pictured instead of the window). Use `STACHE_SNAPSHOT_DELAY=<seconds>` (default 4) for pages that take longer to scan, such as Projects. `STACHE_SNAPSHOT_HEIGHT=<points>` makes the window taller first, to see the bottom of long pages. `STACHE_SNAPSHOT_HOVER=<segment>` (Used, Cleanable, Purgeable or Free) shows the Overview storage bar's hover card for that segment. `STACHE_SNAPSHOT_SETTINGS=<tab>` (general, appearance, app-icon, projects or command-line) opens Settings on that tab and pictures it instead. Glass effects (the sidebar, the bar's edge blur) don't show up in these pictures.
