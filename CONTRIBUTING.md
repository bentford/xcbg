# Contributing

## Build and test

```bash
scripts/run.sh     # build xcbg.app (with xcb built from ~/Devel/xcb) and open it
swift test         # unit tests
```

See the README for `bundle.sh` options.

## Releasing

Releases are built and published by GitHub Actions (`.github/workflows/release.yml`) on a GitHub-hosted macOS runner (`macos-latest`) when you push a version tag.

1. Run `scripts/bump-version.sh` to bump the patch version in `VERSION`. Use `--revert-version` to undo it. For a minor or major bump, edit `VERSION` by hand.
2. To ship a newer xcb, set `XCB_VERSION` to a published xcb release (such as `0.3.6`). The workflow downloads that release's universal binary. It doesn't build xcb from source.
3. In `CHANGELOG.md`, rename `## [Unreleased]` to the new version (such as `## [0.2.0]`). That section becomes the release notes. Preview them with `scripts/release-notes.sh 0.2.0`.
4. Commit, open a PR, and merge to `main`.
5. Tag the merge commit and push the tag:

   ```bash
   git checkout main && git pull
   git tag v0.2.0
   git push origin v0.2.0
   ```

6. Watch it: `gh run watch` (pick the Release run).

The workflow then:
- checks that the tag matches `VERSION`
- runs the unit tests
- downloads xcb `XCB_VERSION` from its GitHub Release and verifies the checksum
- builds a universal (arm64 + x86_64) `xcbg.app`, ad-hoc signed, with xcb in `Contents/Helpers`
- publishes a GitHub Release with `xcbg-macos-universal.zip` and its `.sha256` checksum

To try the release build locally:

```bash
XCB_BIN="$(scripts/fetch-xcb.sh)" CONFIG=release UNIVERSAL=1 scripts/bundle.sh
lipo -info build/xcbg.app/Contents/MacOS/xcbg
```

### If something goes wrong

- **The workflow fails before publishing.** Nothing was released. Delete the tag (`git push origin :refs/tags/v0.2.0 && git tag -d v0.2.0`), fix it on a branch, merge, and tag again.
- **The release is broken.** Fix it and release a new patch version. To pull the release meanwhile: `gh release delete v0.2.0 --cleanup-tag --yes`.
- **The notes are wrong.** `gh release edit v0.2.0 --notes-file <file>`. No rebuild is needed.

