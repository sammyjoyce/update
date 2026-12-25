# update

**This project is retired.** v1.1.0 is the last release. There will be no more fixes, and this repository is going to be archived.

**If you have v1.0.0, move to v1.1.0 or uninstall it.** For apps that announce new versions through a Sparkle feed, `apps update` in v1.0.0 downloaded the file named in the feed and copied it over your installed app. It compared the bundle ID and nothing else. It never checked the code signature or the Sparkle signature, so anyone able to change the feed or the download could have put their own app in place of yours. With `--allow-sudo` it could do this as root. And if copying the new app failed, it could delete the backup of the old one.

v1.1.0 can no longer replace an app itself. That code is gone. What is left:

- It installs updates through Homebrew (`brew`) and the App Store (`mas`), which do their own checks.
- For Sparkle, GitHub and Electron apps it still tells you that a newer version exists. `apps update` then ends with the status `manual_update_required` and a non-zero exit code, also with `--dry-run`. Install those updates with the app's own updater or from the developer's website.
- It refuses plans saved by v1.0.0 that contain a `bundle_replace` action, and it refuses `--allow-sudo`.

To move to v1.1.0:

```bash
brew update && brew upgrade sammyjoyce/update/update
# or, if you used the install script, run it again
curl -fsSL https://raw.githubusercontent.com/sammyjoyce/update/main/scripts/install.sh | bash
```

To uninstall:

```bash
brew uninstall update && brew untap sammyjoyce/update
# or, if you used the install script
rm ~/.local/bin/update
# settings and saved state
rm -r ~/.config/update ~/.local/share/update
```

## What it does

- scans installed macOS apps from one or more directories
- checks for updates across:
  - Homebrew casks (only casks you already installed)
  - Mac App Store
  - Sparkle feeds
  - GitHub releases, for apps you list under `manual_sources` in the config file
  - Electron updater metadata
- installs updates from Homebrew and the Mac App Store, and only from those two
- previews update and adoption plans before execution
- supports ignore rules and version skips
- exposes config and command metadata through CLI schema commands
- emits `json`, `ndjson`, `plain`, or human-readable output

## Requirements

- macOS 14+
- to build from source, a Swift 6 toolchain from Xcode or the Xcode Command Line Tools

Optional tools:

- `brew` for Homebrew-backed checks, updates, and adoption
- `mas` for Mac App Store updates

## Installation

### Option 1: Homebrew tap

```bash
brew install sammyjoyce/update/update
```

### Option 2: Direct install script

```bash
curl -fsSL https://raw.githubusercontent.com/sammyjoyce/update/main/scripts/install.sh | bash
```

Install a specific version:

```bash
curl -fsSL https://raw.githubusercontent.com/sammyjoyce/update/main/scripts/install.sh | bash -s -- --version v1.1.0
```

Install to a custom directory:

```bash
curl -fsSL https://raw.githubusercontent.com/sammyjoyce/update/main/scripts/install.sh | bash -s -- --bin-dir /usr/local/bin
```

### Option 3: Build from source

```bash
git clone https://github.com/sammyjoyce/update.git
cd update
swift build -c release
```

The compiled binary will be available at:

```bash
.build/release/update
```

## Quick start

### 1. Scan installed apps

```bash
update scan --format json
```

### 2. List tracked apps

```bash
update apps list --format json
```

### 3. Check one app for updates

```bash
update apps check 'name:Google Chrome' --provider brew --format json
```

### 4. Preview an update without changing anything

```bash
update apps update 'name:Google Chrome' --provider brew --dry-run --format json
```

### 5. Inspect the config and schema surface

```bash
update config show --scope effective --format json
update schema commands --format json
update schema command apps.check --format json
```

## Core command groups

### App lifecycle

```bash
update apps list [selectors...]
update apps get <selector>
update apps check [selectors...]
update apps sources <selector>
update apps update [selectors...] [--all]
update apps adopt [selectors...] [--all]
```

### Ignore and skip management

```bash
update ignores list
update ignores add [selectors...]
update ignores remove [selectors...]

update skips list
update skips add <selector>
update skips remove [selectors...]
```

### Environment, config, and introspection

```bash
update scan run
update doctor run

update config show
update config get <key>
update config set <key> <value>
update config unset <key>
update config reset [key]

update schema commands
update schema command <group.command>
update schema config
update schema errors
update schema examples <group.command>

update completions <shell>
```

## Compatibility aliases

The canonical interface is grouped (`update apps check`, `update ignores add`, and so on), but the CLI also ships compatibility aliases for convenience:

```bash
update list
update check
update sources
update update
update adopt
update ignore
update unignore
update skip
update unskip
update scan
update doctor
```

For automation and generated scripts, prefer the grouped form.

## Selector forms

The CLI supports typed selectors:

```text
id:app_...
bundle:com.google.Chrome
path:/Applications/Google Chrome.app
name:Google Chrome
```

An `id:` is only good until the next scan. Every scan gives all apps new ids and keeps the old records, so after a second scan `name:`, `bundle:` and `path:` can match two records and fail with `ambiguous_selector`. To start clean, delete `~/.local/share/update/state.json` before you scan again. That also deletes your ignores and skips.

## Output modes

`update` is designed for both humans and automation.

- TTY stdout defaults to human-readable output
- non-TTY single-item output defaults to JSON
- non-TTY collection output defaults to NDJSON

You can force a format explicitly:

```bash
update apps list --format json
update apps list --format ndjson
update apps list --format plain
```

Field masks are supported on read commands:

```bash
update apps list --fields app_id,name,installed_version,update_state --format json
```

## Safety model

- use `--dry-run` before mutating commands
- live app updates and adoption require confirmation unless you pass `--yes`
- non-interactive mutation without confirmation fails instead of guessing
- `update` never writes to an app bundle. `brew` and `mas` do that.

`apps update` exits with:

| Code | Meaning |
| --- | --- |
| 0 | everything was updated, already up to date or skipped |
| 1 | at least one app failed or has to be updated by hand, and none was updated |
| 2 | invalid input, such as a refused plan or `--allow-sudo` |
| 3 | some apps were updated, others failed or have to be updated by hand |
| 4 | confirmation was missing |

In v1.0.0 it exited with 0 even when every app failed. With `--dry-run`, "updated" means "would be updated".

## Release and distribution

Releases have three files:

- `update-macos-arm64.tar.gz`
- `update-macos-x86_64.tar.gz`
- `checksums.txt`

`scripts/package_release.sh` builds the archives. The workflows in `.github/workflows/` no longer run.

## Examples

### Check update evidence for a single app

```bash
update apps sources 'name:Google Chrome' --format json
```

### Ignore update prompts for one app

```bash
update ignores add 'name:Google Chrome' --scope updates --reason 'managed elsewhere' --format json
```

### Skip one specific version

```bash
update skips add 'name:Google Chrome' --version 146.0.7680.165 --format json
```

### Generate shell completions

```bash
update completions zsh > _update
update completions bash > update.bash
update completions fish > update.fish
```

## Development

### Build

```bash
swift build
```

### Test

```bash
swift test
```

### Useful local checks

```bash
swift run update --help
swift run update doctor run --format json
swift run update apps check 'name:Google Chrome' --provider brew --format json
swift run update apps update 'name:Google Chrome' --provider brew --dry-run --format json
```

## Repository layout

```text
.github/workflows/
scripts/
Package.swift
Sources/
  update/
  UpdateCore/
Tests/
  UpdateCoreTests/
  UpdateCLITests/
```

- `Sources/update/` contains the CLI entrypoints and command wiring
- `Sources/UpdateCore/` contains the models, services, coordinators, and provider logic
- `scripts/` contains packaging, installer, and tap update scripts
- `Tests/UpdateCoreTests/` contains core regression tests
- `Tests/UpdateCLITests/` runs the built binary against invented apps in a temporary folder

## Notes

- The spec source file under `docs/specs/` is intentionally kept out of git.
- No license file has been added yet.
