<div align="center">
  <img src="docs/app-icon.png" alt="Stache app icon" width="128">
  <h1>Stache</h1>
  <p>Clean up everything your developer tools leave behind.</p>
</div>

![Stache's Overview page, showing available disk space and how much each tool is holding](docs/screenshot.png)

## Features

- **Overview**: your disk split into used, cleanable, purgeable and free, and how much each tool is holding.
- **Developer**: Xcode, Android Studio, Homebrew, package caches, and build folders across your projects, like npkill for every language.
- **AI**: Apple Intelligence's on-device models, and Claude Code, Codex and T3 Code sessions, caches and local models.
- **Mac**: OnyX-style caches, logs and upkeep tasks, plus an uninstaller that takes an app's leftovers with it.

## Install

Download the latest `Stache-x.y.z.dmg` from [Releases](../../releases), open it, and drag Stache to Applications. Stache needs macOS 26 or later.

## Command line

Choose **Stache › Install Command Line Tool…** to add the `stache` command, then run `stache help`:

```sh
stache storage                # disk space right away
stache overview               # disk space and what every page found
stache xcode                  # list what one page finds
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

[MIT](LICENSE)
