# Releasing to TestFlight

A local flow: you archive on your Mac and Xcode sends the build to App Store
Connect. There is no CI step and no API key.

## Prerequisites

- Xcode signed in to the Apple Developer account that owns `dev.lanework.mobile`
  (Xcode > Settings > Accounts). Signing is automatic.
- The app record for `dev.lanework.mobile` exists in App Store Connect.
- A signing team, from either place (both stay out of git):
  - `DEVELOPMENT_TEAM` in `ios/Config/Local.xcconfig`, or
  - `LANEWORK_TEAM` in your environment.
- A clean working tree (or pass `--allow-dirty`, see below).

The `LANEWORK_APP_BUNDLE_ID` override in `Local.xcconfig` is for device builds
and is ignored here: the script forces `dev.lanework.mobile`.

## Commands

```sh
mise run testflight:build    # archive Release, export an .ipa, no upload
mise run testflight:upload   # archive Release and upload to App Store Connect
```

Output goes to `.agents/artifacts/testflight/` (git-ignored). The build number
is `git rev-list --count HEAD`, so each new commit gives a higher one. App Store
Connect rejects a build number it has already received, so commit before
uploading again. The script says so when that number was already archived
locally.

The script refuses to run when the Release bundle id is not
`dev.lanework.mobile`, when no team is set, or when the tree is dirty. To pass
the dirty-tree check, run `scripts/testflight.sh --upload --allow-dirty`; the
build number then does not identify the exact source.

`ITSAppUsesNonExemptEncryption` is `false` in `ios/project.yml` (standard
encryption only), so App Store Connect does not ask the export compliance
question.

## What the tester does

1. After processing (10 to 30 minutes) the build appears in App Store Connect >
   TestFlight. Add it to an internal group (first external build needs Beta App
   Review).
2. Install TestFlight on the iPhone, accept the invite, install Lanework.
3. Pair with the desktop app as usual.
