<div align="center">
  <img src="docs/app-icon.png" alt="Stache app icon" width="128">
  <h1>Stache</h1>
  <p>A native Mac app that clears the caches and build leftovers developer tools pile up: Xcode, Android Studio, Homebrew, AI agents like Claude Code and T3 Code, and more. It's free, open source, and clear about what it deletes.</p>
</div>

## Features

- 💽 Storage front and center: an Overview with your disk split into used, cleanable, purgeable and free, what each tool is holding, the Trash, and how much Stache has cleaned so far, plus a disk meter in the sidebar on every page
- 🧹 One app for every developer tool's leftovers, one page per tool
- 📦 npkill for every language: find `node_modules`, `target`, `.build`, `.venv` and more across your projects, and clear the ones you haven't touched in months
- ⚡ Fast scans: folders are measured with `getattrlistbulk` on several threads, with a live running total per category
- 🧮 Honest sizes: shows what removing something actually frees, after APFS clones and hard links
- 🛟 Safe by default: moves files to the Trash, only touches the folders each page owns, and labels what can't be recovered
- 🔍 Review before removing: every clean opens a list of the exact files each item removes, or the command it runs, with sizes. Untick a file to keep it, like an app's settings when uninstalling it
- 🧓 **Select → Older Versions, Keep Newest** on any page picks every version that has a newer one installed: device support, SDK packages, Gradle, Homebrew kegs, pnpm stores, Playwright and Cypress
- 🎨 Nine color themes (the same set as unibrow) plus System, Light or Dark mode, in **Settings → Appearance**
- 🖥️ Native SwiftUI for macOS 26, with no Electron and no background services

### Overview

Opens on launch and scans every page in the background (it only reads, and takes a couple of seconds). It shows:
- Available space, as Finder counts it, and a bar split into **Used**, **Cleanable** (what Stache found), **Purgeable** (space macOS frees on its own) and **Free**
- What cleaning everything would bring you to
- Each page's cleanable total, with **Scan Everything**
- The Trash's size, with **Empty Trash**, since files moved there still use space. Reading the Trash needs Full Disk Access
- How much Stache has cleaned, in total and this session

### Xcode

| What | Notes |
|---|---|
| **Derived Data** | One row per project, named from its workspace. Flags builds whose project no longer exists |
| **Simulators** | Every simulator with its size and last use. Flags unavailable and never-used ones. Running simulators can't be selected |
| **Simulator Runtimes** | Each runtime with its size and how many simulators use it. Removed with `simctl runtime delete` |
| **Device Support** | Debug symbols per OS version, with the newest marked |
| **Archives** | Name, version and build, marked as unrecoverable since they hold your dSYMs. Each shows whether it was uploaded to App Store Connect. Empty date folders left by deleted archives are listed too, and removing an archive alone in its date folder takes the folder with it |
| **Caches and Logs** | Xcode, SwiftPM, CocoaPods, Previews, CoreSimulator and documentation caches, plus device and simulator logs |

Custom Derived Data and Archives locations set in Xcode's settings are picked up automatically.

### Android Studio

| What | Notes |
|---|---|
| **Emulators** | Every virtual device with its Android version and last use. Flags ones whose system image is gone and ones never started. Running emulators can't be selected |
| **System Images** | Each image with how many emulators use it |
| **SDK Packages** | Build tools, SDK platforms, sources, NDKs and CMake, one row per version, with the newest marked |
| **Gradle** | Downloaded dependencies, the build cache, per-version caches, wrapper downloads, toolchain JDKs and the archives they were unpacked from, daemon logs and Kotlin/Native toolchains. Flags a running Gradle daemon |
| **Caches and Logs** | Android Studio's indexes and caches (local history is kept), its logs, the SDK Manager's cache, and everything left by older Android Studio versions |

`ANDROID_HOME`, `ANDROID_AVD_HOME` and `GRADLE_USER_HOME` are respected when set.

### Homebrew

| What | Notes |
|---|---|
| **Cleanup** | The download cache and old versions left after upgrades |
| **Unneeded Dependencies** | What `brew autoremove` would remove |
| **Formulae** | Everything you installed, by size, with updates available and how many formulae need each one |
| **Casks** | Apps installed with Homebrew, flagging ones whose app was already deleted |

### Projects

Like npkill, but for every language: finds the build folders inside your code folders so you can clear out the ones you're not working on.

| What | Folders |
|---|---|
| **JavaScript** | `node_modules`, `.next`, `.nuxt`, `.svelte-kit`, `.turbo`, `.parcel-cache`, `.angular`, `.expo`, `.docusaurus`, `.pnpm-store` |
| **Swift and Xcode** | `.build`, `Pods`, `DerivedData`, and `build` next to an Xcode project |
| **Rust** | `target` |
| **Python** | `.venv` and `venv`, `.tox`, `.pytest_cache`, `.mypy_cache`, `.ruff_cache` |
| **Android, Gradle and Flutter** | `build`, `.gradle`, `.cxx` and `.externalNativeBuild` (native C/C++ builds), `.kotlin`, `.dart_tool` |
| **Other** | Elixir `_build` and `deps`, Zig `.zig-cache` and `zig-out`, `.terraform` |

- A folder only counts when its project file is beside it (`package.json` for `node_modules`, `Cargo.toml` for `target`, …), so a folder that happens to be called `build` is left alone
- Each row shows when the project was last worked on. Projects untouched for 3+ months are flagged, and **Select → Untouched for 3+ Months** picks them all
- Build folders written to in the last hour are flagged, since a dev server is probably using them
- Sort by size, least recently used or name
- Searches `~/projects`, `~/Developer`, `~/code` and similar folders it finds. Pick your own in **Settings → Projects**

### Package Caches

| What | Notes |
|---|---|
| **JavaScript** | npm cache, npx packages and logs, pnpm stores and metadata, Yarn 1 and 2+, Bun, Deno, Corepack, Expo Go downloads and templates, TypeScript type downloads. Older pnpm store versions (`v3`, `v10`) are flagged |
| **Python** | pip, uv, Poetry (cache, downloads and virtual environments), Pipenv, pre-commit |
| **Rust** | Cargo's registry and git checkouts, sccache |
| **Go** | Module cache, removed with `go clean -modcache` since Go makes it read-only, and the build cache |
| **Other Languages** | Maven, Composer, Bundler, Dart and Flutter, Hex, Zig, Carthage |
| **Browsers and Tools** | Playwright browsers (older revisions flagged), Cypress versions, Puppeteer, Electron and electron-builder downloads, node-gyp headers |
| **Docker** | Unused images, stopped containers, unused volumes and build cache, removed with `docker … prune`. Volumes are marked as possibly holding data |

- Sizes are what removing frees: pnpm and uv clone files into projects on APFS, so a store only counts the part no project shares
- Caches other pages own stay there: SwiftPM and CocoaPods on Xcode, Gradle on Android Studio, Hugging Face on AI Agents
- `CARGO_HOME`, `GOPATH`, `GOMODCACHE`, `GOCACHE`, `UV_CACHE_DIR`, `XDG_CACHE_HOME` and `npm_config_cache` are respected when set

### Apple Intelligence

| What | Notes |
|---|---|
| **On-device models** | How much space macOS's models take, grouped by what uses them: foundation models, Xcode code completion, Siri, Photos, language data and more. When macOS keeps several versions of one model, like Xcode's three code-completion models, it lists them and marks the older ones as likely unused. Read from macOS's asset service |
| **Menus and buttons** | Switches for the "Ask Siri" item in right-click menus and Siri's floating writing buttons, which macOS has no setting for. They write feature-flag overrides in `/Library/Preferences/FeatureFlags`, ask for your password, and take effect after a restart |

- The models live in a folder System Integrity Protection guards, so Stache doesn't delete them. Turning Apple Intelligence off in System Settings lets macOS remove them. For removing them right away, the page points to [RemoveMacAI](https://github.com/omlahore/RemoveMacAI)

### AI Agents

| What | Notes |
|---|---|
| **Conversations** | Claude Code sessions per folder (T3 threads show their title) and Codex sessions per month. Flags folders that no longer exist. Claude Code's project memory is never touched |
| **Agent Workspaces** | T3 Code worktrees, removed with `git worktree remove`, which refuses any with uncommitted changes. Plus scratch folders |
| **Caches and Logs** | Claude Code, Claude, T3 Code, Codex, Gemini CLI, OpenCode and Cursor logs and caches. Web caches of Electron apps without signing you out. Old T3 runtimes |
| **Local Models** | Ollama, LM Studio and Hugging Face downloads |

### Maintenance

General Mac cleanup and upkeep, in the spirit of OnyX. It lists what's left in `~/Library/Caches` and `~/Library/Logs` after the other pages take theirs, so nothing is counted twice.

| What | Notes |
|---|---|
| **App Caches** | Caches apps and tools keep, named after their app. Update downloads (electron-updater, Squirrel `ShipIt`) are flagged. Open apps can't be selected |
| **Browser Caches** | Safari, Chrome, Firefox, Brave, Edge, Arc, Opera, Vivaldi and others. Sign-ins, history and bookmarks are kept. Open browsers can't be selected |
| **System Caches** | Caches macOS and Apple's apps keep. A few that hold real data (CloudKit, iCloud Drive, HomeKit) are left alone |
| **Logs** | Diagnostic logs apps write, plus the older compressed system logs in `/var/log` (asks for an administrator password) |
| **Crash Reports** | Crash and hang reports in `~/Library/Logs/DiagnosticReports`, and system ones in `/Library/Logs/DiagnosticReports` |
| **Trash and Snapshots** | The Trash, emptied by Finder so it works without Full Disk Access (macOS asks once whether Stache may control Finder), and Time Machine's local snapshots, deleted with `tmutil` after an administrator password |
| **Upkeep Tasks** | Rebuild Launch Services, reset Quick Look thumbnails, clear font caches, check the startup disk, flush the DNS cache and rebuild the Spotlight index. The last two ask for an administrator password. Tasks free no space and stay listed after they run |

### Uninstaller

| What | Notes |
|---|---|
| **Apps** | Everything in `/Applications` and `~/Applications`, each removed together with its preferences, caches, containers, saved windows, logs, web data and launch agents. Open apps can't be selected. Apps aren't counted as cleanable space |
| **Leftovers** | Files named after apps that are no longer installed anywhere Spotlight can see, like a deleted app's preferences and caches |

- Files are matched by bundle ID, so `com.example.App.helper` goes with `com.example.App`, but not if another installed app has the longer ID. Folders named after the app (`Application Support/Example`) are matched only when removing that app
- A leftover is only listed when something shows it came from an app with windows (a container, saved window state, or window positions in its preferences), so command-line tools' files aren't mistaken for leftovers. Apple's own files are never listed
- Removing apps needs **App Management** access, and removing containers needs **Full Disk Access**. The page says so when either is missing. Apps installed for all users (App Store, installers) are removed in Finder, and their leftovers can then be removed here

### Coming soon

The **Roadmap** tab in the app lists what Stache doesn't clean yet: Apple Intelligence models, app updates and update leftovers, iPhone backups, installers in Downloads, old language versions, editor storage, JetBrains IDEs and more, each marked Next up, Planned, Idea or Limited by macOS.

## Safety

- **Trash first.** Files go to the Trash unless you switch to immediate deletion in Settings.
- **Allowed folders only.** Each page lists the folders it may remove from, and every path is checked against that list before anything is touched. Symlinked parents are resolved, so a link can't redirect a delete elsewhere.
- **Clear labels.** Each item shows whether it rebuilds itself, downloads again when needed, or can't be recovered, and the confirmation says so before anything is removed.
- **Official tools where they exist.** Simulators and runtimes are removed with `xcrun simctl`, not by deleting their folders.

## Install

Download the latest `Stache-x.y.z.dmg` from [Releases](../../releases), open it, and drag Stache to Applications. Stache needs macOS 26 or later.

## Build from source

Requires Xcode 26 or later.

```sh
git clone <this repo>
cd stache
cp Config/Signing.example.xcconfig Config/Signing.local.xcconfig   # then add your team ID
make run
```

| Command | What it does |
|---|---|
| `make run` | Build and open the app |
| `make test` | Run StacheKit's tests |
| `make cli` | Build the `stache` command-line tool into `build/stache` |
| `make release` | Build a signed, notarized DMG (see `scripts/release.sh` for setup) |

### Command line

The same scanners power the `stache` command. It ships inside the app: choose **Stache › Install Command Line Tool…** (or Settings › Command Line) to link it into `/usr/local/bin`, so it updates with the app. To build it on its own:

```sh
make cli
build/stache help                         # commands, pages and examples
build/stache overview                     # disk space, what every page found, and the Trash
build/stache xcode                        # list one page: android, homebrew, projects, package-caches, ai-agents, maintenance, uninstaller
build/stache projects .                   # search this folder for build folders, like npkill
build/stache maintenance run --dry-run    # see what Maintenance would clean
build/stache maintenance run              # clean app caches, browser caches, logs and crash reports
```

Only `maintenance run` changes anything. It lists what it will remove and asks first (`--yes` skips that). It moves files to the Trash unless the app is set to delete them, or you pass `--delete`. `--only` and `--include` pick what to clean, including the Trash, Time Machine snapshots and upkeep tasks like `dns` or `launch-services`; anything that needs an administrator password also needs `--admin`. See `build/stache help maintenance`.

## How it's built

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## License

[MIT](LICENSE)
