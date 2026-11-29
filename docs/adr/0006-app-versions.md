---
title: "ADR-0006: YYYY.M.N versions, a build number, and the commit in every build"
status: Accepted
date: 2026-11-28
---

# ADR-0006: App versions

**Status:** Accepted. Replaces item 5 of [ADR-0003](0003-build-and-packaging.md).

## Decision

1. **Two numbers, committed in `Resources/Info.plist`.** `CFBundleShortVersionString` is the
   version, `YYYY.M.N`: year, month without a leading zero, and N counting that month's
   releases from 1. `CFBundleVersion` is the build number, the version as `YYYYMMNN` with
   month and N padded to two digits (`2026.12.1` is `20261201`). The build copies both
   unchanged.
2. **Every build records its commit.** `make app` reads `HEAD`'s short commit before it builds
   anything, adds `-dirty` when the working tree has changes (untracked files included), and
   writes the result to the `LimitgaugeCommit` key of the bundle's `Info.plist`. A source tree
   without git gets no key.
3. **The app shows `<version> (<commit>)`** at the foot of the Settings window, or the version
   alone when the bundle has no commit.
4. **A release is one commit and its tag.** One commit on `main` raises both numbers and
   changes nothing else, and the tag `v<version>` goes on that commit. The tag is pushed and
   gets a GitHub Release. Other commits leave both numbers alone, so a build between releases
   shows the last release's version and its own commit.
