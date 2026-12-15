<div align="center">
  <img src="docs/app-icon.png" alt="Stache app icon" width="128">
  <h1>Stache</h1>
  <p>A native Mac app that clears the caches and build leftovers developer tools pile up: Xcode, Homebrew, AI agents like Claude Code and T3 Code, and more. It's free, open source, and clear about what it deletes.</p>
</div>

## Features

- 💽 Storage front and center: an Overview with your disk split into used, cleanable, purgeable and free, what each tool is holding, the Trash, and how much Stache has cleaned so far, plus a disk meter in the sidebar on every page
- 🧹 One app for every developer tool's leftovers, one page per tool
- 📦 npkill for every language: find `node_modules`, `target`, `.build`, `.venv` and more across your projects, and clear the ones you haven't touched in months
- ⚡ Fast scans: folders are measured with `getattrlistbulk` on several threads, with a live running total per category
- 🧮 Honest sizes: shows what removing something actually frees, after APFS clones and hard links
- 🛟 Safe by default: moves files to the Trash, only touches the folders each page owns, and labels what can't be recovered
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
| **Archives** | Name, version and build, marked as unrecoverable since they hold your dSYMs |
| **Caches and Logs** | Xcode, SwiftPM, CocoaPods, Previews, CoreSimulator and documentation caches, plus device and simulator logs |

Custom Derived Data and Archives locations set in Xcode's settings are picked up automatically.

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
| **Android, Gradle and Flutter** | `build`, `.gradle`, `.dart_tool` |
| **Other** | Elixir `_build` and `deps`, Zig `.zig-cache` and `zig-out`, `.terraform` |

- A folder only counts when its project file is beside it (`package.json` for `node_modules`, `Cargo.toml` for `target`, …), so a folder that happens to be called `build` is left alone
- Each row shows when the project was last worked on. Projects untouched for 3+ months are flagged, and **Select → Untouched for 3+ Months** picks them all
- Build folders written to in the last hour are flagged, since a dev server is probably using them
- Sort by size, least recently used or name
- Searches `~/projects`, `~/Developer`, `~/code` and similar folders it finds. Pick your own in **Settings → Projects**

### AI Agents

| What | Notes |
|---|---|
| **Conversations** | Claude Code sessions per folder (T3 threads show their title) and Codex sessions per month. Flags folders that no longer exist. Claude Code's project memory is never touched |
| **Agent Workspaces** | T3 Code worktrees, removed with `git worktree remove`, which refuses any with uncommitted changes. Plus scratch folders |
| **Caches and Logs** | Claude Code, Claude, T3 Code, Codex, Gemini CLI, OpenCode and Cursor logs and caches. Web caches of Electron apps without signing you out. Old T3 runtimes |
| **Local Models** | Ollama, LM Studio and Hugging Face downloads |

### Coming soon

Android Studio · Package caches (npm, pnpm, Yarn, Bun, pip, uv, Cargo, Go, Docker) · Maintenance (run picked cleanups in one go, plus macOS upkeep) · Homebrew updates · Sparkle update leftovers · Uninstaller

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
| `make cli` | Build the `stache` command-line tool |
| `make release` | Build a signed, notarized DMG (see `scripts/release.sh` for setup) |

### Command line

The same scanners power a small read-only CLI:

```sh
make cli
build/stache xcode      # or: homebrew, projects, ai-agents
build/stache projects . # search this folder for build folders, like npkill
```

## How it's built

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## License

[MIT](LICENSE)
