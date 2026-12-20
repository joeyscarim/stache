<div align="center">
  <img src="docs/app-icon.gif" alt="Stache's icon: a cyclops with a mustache, glancing around and blinking" width="128">
  <h1>Stache</h1>
  <p>macOS cache and app cleaner</p>
</div>

![Stache's Overview page, showing available disk space and how much each tool is holding](docs/screenshot.png)

## Features

- **Overview**
  - Your disk split into used, cleanable, purgeable and free, and how much each tool is holding.
- **Developer**
  - **Xcode**: Derived Data, simulators, runtimes, device support, archives and caches.
  - **Android Studio**: emulators, system images, SDK packages, Gradle caches and old Android Studio versions.
  - **Homebrew**: updates for command-line tools and other packages, with Update All, plus the download cache, old versions, unneeded dependencies, apps deleted outside Homebrew that it still lists, and every formula and cask by size.
  - **Projects**: `node_modules`, `target`, `.build`, `.venv` and other build folders across your code, like npkill for every language.
  - **Package Caches**: npm, pnpm, Yarn, pip, uv, Cargo, Go, Maven, Docker and more.
- **AI**
  - **Apple Intelligence**: how much space macOS's on-device models take, and switches for Siri's menu items and writing buttons.
  - **AI Agents**: Claude Code and Codex sessions, T3 Code worktrees, agent caches and local models.
- **Mac**
  - **Maintenance**: leftover app, browser and system caches, logs, crash reports, the Trash, and upkeep tasks like rebuilding Spotlight.
- **Apps**
  - **All Apps**: every app in one list, with its size and when you last opened it, and uninstalling with its preferences, caches and containers. Apps update from here too: Homebrew apps with brew, Sparkle apps installed in place (checked against the developer's signature), and App Store apps in the App Store.
  - **App Leftovers**: settings, caches and containers that deleted apps left behind.

## Install

Download the latest `Stache-x.y.z.dmg` from [Releases](../../releases), open it, and drag Stache to Applications. Stache needs macOS 26 or later.

## Command line

Choose **Stache › Install Command Line Tool…** to add the `stache` command, then run `stache help`:

```sh
stache storage                # disk space right away
stache overview               # disk space and what every cleaner found
stache xcode                  # list what one cleaner finds
stache updates                # apps and tools with an update waiting
stache maintenance run        # clean caches, logs and crash reports
```

## Build from source

Requires Xcode 26 or later.

```sh
git clone <this repo>
cd stache
cp Config/Signing.example.xcconfig Config/Signing.local.xcconfig   # then add your team ID
make run
```

`make test` runs the tests, `make cli` builds the command into `build/stache`, and `make release` builds a signed, notarized DMG. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it's built.

## License

[MIT](LICENSE), except the Stache name and app icon, which are not covered by it. The app includes [Sparkle](https://sparkle-project.org), under its own license, shown in the app's About window.
