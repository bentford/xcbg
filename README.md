# xcbg

<img src="Resources/AppIcon-1024.png" alt="xcbg app icon" width="128">

Xcode build GUI (xcbg) is a native Mac frontend for [xcb](https://github.com/bentford/xcb).
One window, one tab per workspace, each with its own log of build, test, and app output.

![xcbg streaming app logs from two simulators side by side](docs/screenshots/xcbg.png)

## Install

Download `xcbg-macos-universal.zip` from the [latest release](https://github.com/bentford/xcbg/releases/latest), unzip it, and move `xcbg.app` to `/Applications`. It includes xcb, so you don't need to install xcb separately. You still need Xcode and `xcbeautify` (`brew install xcbeautify`).

The app is ad-hoc signed, not notarized, so macOS blocks it the first time. Either open it, then click **Open Anyway** in System Settings → Privacy & Security, or clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/xcbg.app
```

## Run it from source

```bash
scripts/run.sh            # build xcbg.app (with xcb inside) and open it
scripts/run.sh --attach   # same, but run in this terminal to see xcbg's own output
open -a "$PWD/build/xcbg.app" ~/path/to/project   # open a project in it
swift test                # unit tests
```

`scripts/bundle.sh` builds `build/xcbg.app`. It builds xcb from source (`XCB_SRC`,
default `~/Devel/xcb`) into `.build/xcb` and copies it to `Contents/Helpers/xcb`.
To use a prebuilt xcb instead, set `XCB_BIN` (the release workflow passes the binary from xcb's release; see
`CONTRIBUTING.md`). If xcb's release build fails to link (seen with Xcode 27.2), it falls back to a debug
build of xcb. You can also open `Package.swift` in Xcode, but that runs the bare
executable without the bundled xcb, so it falls back to `~/bin/xcb` (or `XCBG_XCB`).

Requires macOS 14+, Xcode, and `xcbeautify` (`brew install xcbeautify`).

The app icon is drawn in code by `scripts/icon/render-icon.swift`. After changing it, run
`scripts/icon/make-icns.sh` to regenerate `Resources/AppIcon.icns`, which `bundle.sh` copies
into the app, and `Resources/AppIcon-1024.png`, which this README shows.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘B | Build (`xcb build`) |
| ⌘R | Build and run (`xcb build run`), then stream logs (`xcb log`) if "Logs After Run" is on |
| ⌘U | Test (`xcb test`) |
| ⌥⌘L | Stream logs |
| ⌘. | Stop (Ctrl+C to the whole process group, then SIGTERM, then SIGKILL) |
| ⌘K | Clear log |
| ⌘O | Open workspace (a .xcworkspace, a .xcodeproj, or a folder) |
| ⌘1–⌘9, ⌃1–⌃9 | Switch to workspace N |
| ⌘⇧] / ⌘⇧[ | Next / previous workspace |
| ⌘F | Find in log |

## How it works

- **xcb runs as a subprocess, not as a library.** XCBCore's only public entry point is
  `XCB.main(argv)`, which writes to the process's stdout, reads `.xcbrc` from the current
  directory, and `exec`s `log stream` for `xcb log`. All of that would conflict with a GUI
  process running several workspaces at once. Each run is spawned in its own process group
  (`ChildProcess`), with output streamed into the workspace's log.
- **`.xcbrc` (Preferences → "Use .xcbrc", on by default).** Each project's `.xcbrc` is
  read when it opens, whenever xcbg becomes active (so `xcb select` in a terminal shows
  up), and before every run. Choosing a scheme or simulators in the window writes them back
  the way `xcb select` does (`SCHEME`, `DESTINATION_TYPE`, `SIMULATOR_ID`/`NAME`/`OS`,
  `SIMULATOR_IDS`, `WORKSPACE`), keeping other keys, comments and line order. Runs pass
  `-w`, `-s` and `-d simulator` and let xcb take the simulators from the file.
- **Flags only (the preference off).** Every run passes `-w`, `-s`, `-d simulator` and
  `--simulator-id`, and `.xcbrc` is never written; it only fills in missing settings when
  a workspace is first opened.
- **Several simulators.** Turn on "Multiple simulators" in the simulator picker and check
  the ones to use; the first checked is primary. The log splits into a column per
  simulator, and after a run, one `xcb log` streams into each. Build (⌘B) and Test (⌘U)
  use the primary only.
  - With `.xcbrc`, xcb runs on all of them itself from `SIMULATOR_IDS` (one build, parallel
    installs, its own summary), with that output in the primary's column.
  - Flags only, xcb can't be given several simulators, so xcbg runs `xcb build run` on the
    primary (with `--no-only-active-resources`), then `xcb run` on the others in parallel,
    each in its own column. If one simulator fails, the others carry on.
- **Simulator and scheme pickers** are in the app: simulators from
  `xcrun simctl list devices available -j`, schemes from `xcodebuild -list -json`. The search
  matches like xcb's terminal picker (`17 pro`, `ipad`, `26.2`, or a list number).
- **Logs** render xcb/xcbeautify ANSI colors. Each workspace keeps its own log; the oldest
  lines are dropped past ~2M characters.

## Layout

- `Sources/XcbgCore`: UI-free logic: `ChildProcess`, `Tools` (finding xcb, PATH,
  invocations), simctl/scheme parsing, `PickerMatch`, `ANSIParser`. Tested in `Tests/`.
- `Sources/xcbg`: the SwiftUI app: `WorkspaceStore` (open workspaces, persisted in
  UserDefaults), `WorkspaceSession` (one workspace's settings, log, and process), views.
