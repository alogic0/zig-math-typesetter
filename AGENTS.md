# Project Instructions

## Commit Message Workflow

When creating a commit, first create a temporary file and write the complete
commit message into that file. Then create the commit with
`git commit -F path_to_temp_file`. Do not use `git commit -m`. Remove the
temporary file after the commit succeeds.

## Temporary Files

Remove temporary files when they are no longer needed using plain
`rm path_to_temp_file`, without additional flags.

## Zig Version

Use `./build.sh` for normal local build and test commands. It selects the Zig
version declared by `minimum_zig_version` in `build.zig.zon` and fails clearly
when that compiler is unavailable.

## Scope

Keep the core library independent of Markdown, browser DOM APIs, networking,
filesystems, and global mutable state. Public APIs must make allocator ownership
and source lifetimes explicit.

## Slice Commits

Implement the plan in reviewable slices. After a slice passes its focused
checks, commit it before beginning the next slice. Keep unrelated slices out of
the same commit.
