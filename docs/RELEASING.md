# Release Checklist

## Prepare

- Confirm the worktree is clean and synchronized with its remote.
- Update `src/root.zig`, `build.zig.zon`, and `CHANGELOG.md` to the same version.
- Confirm [Supported commands](SUPPORTED_COMMANDS.md),
  [Compatibility](COMPATIBILITY.md), and the executable registry agree.
- Record provenance and licenses for any external fixture introduced since the
  previous release.

## Verify

Run the pinned compiler through the repository wrapper:

```sh
zig fmt --check build.zig src tests tools
./build.sh test
./build.sh conformance
./build.sh check-wasm
./build.sh -Doptimize=ReleaseSmall check-wasm
```

Then update the consuming Zig Markdown Viewer to an immutable revision and
package hash, run its Zig, Wasm, sanitizer-policy, JavaScript, size, standalone,
and package gates, and smoke-test inline and display math in unpacked Chromium.
Include malformed source, narrow/zoomed layout, dark/high-contrast themes,
printing, selection, keyboard navigation, and supported assistive technology.

## Publish

1. Push the verified release commit.
2. Create and push an annotated `vMAJOR.MINOR.PATCH` tag at that commit.
3. Publish release notes from the matching changelog section.
4. Replace downstream path dependencies with the immutable tag revision and
   Zig package hash, then commit the downstream pin.

Never move a published tag. Correct a released defect with a new version.
