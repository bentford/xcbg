# Changelog

All notable changes to xcbg are documented here. Versions follow [Semantic Versioning](https://semver.org/).

Each release bundles a specific version of [xcb](https://github.com/bentford/xcb), set in `XCB_VERSION`. When it changes, say so under **Changed**.

## [0.1.0]

First release: a native Mac frontend for xcb.

### Added

- One window with a tab per workspace. Each tab has its own log of build, test, and app output, with xcb's and xcbeautify's ANSI colors.
- Build (⌘B), build and run (⌘R), test (⌘U), stream logs (⌥⌘L), stop (⌘.), clear the log (⌘K), and find in the log (⌘F). Open a `.xcworkspace`, a `.xcodeproj`, or a folder with ⌘O, and switch workspaces with ⌘1–⌘9.
- Scheme and simulator pickers. The search matches like xcb's terminal picker (`17 pro`, `ipad`, `26.2`, or a list number).
- Several simulators at once. The log splits into a column per simulator, and after a run, one `xcb log` streams into each.
- Preferences → "Use .xcbrc" (on by default) reads and writes each project's `.xcbrc` the way `xcb select` does, so choices made in a terminal and in xcbg stay in step. With it off, xcbg passes only flags and never writes `.xcbrc`.
- Bundles xcb 0.3.5 at `xcbg.app/Contents/Helpers/xcb`.
