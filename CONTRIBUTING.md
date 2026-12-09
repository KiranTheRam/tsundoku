# Contributing to Tsundoku

Tsundoku is a native Swift 6/SwiftUI reader for Kavita on iPhone and iPad.
Ram owns the app and merges every change. This guide is for contributors,
including those who work without a Mac.

Read `AGENTS.md` before changing the code. It records the UX rules, reader
invariants and progress-sync rules that the app depends on. Coding agents
should read it in full.

## The repository is public

Everything you push is published. Never commit passwords, Kavita Auth Keys,
API keys, certificates, provisioning profiles, `Config/Personal.xcconfig`,
or screenshots of account pages. Install the secret-scanning hook once per
clone:

```sh
brew install gitleaks        # or download from github.com/gitleaks/gitleaks
git config core.hooksPath .githooks
```

CI scans the whole history on every pull request as well.

## Workflow

1. Branch from `main` as `dev/<topic>`, for example `dev/reader-gestures`.
2. Commit and push as you go. Every push to a `dev/` branch:
   - builds a signed app on a GitHub macOS runner and uploads it to
     TestFlight, in your own internal group, which contains only you (about
     20–40 minutes, plus Apple's processing). Ram maps your GitHub username
     to your group; if the run says no group is set up for you, ask him;
   - comments the build number on your pull request, if one is open.
3. Install the build from the TestFlight app and test it.
4. To have the other contributor test it, open the Actions tab, choose
   **Send a build to a tester**, enter the build number and pick their
   group. The build is added to their group within a few minutes, with no
   rebuild. Installing someone else's build replaces your own in the
   TestFlight app; reinstall yours from TestFlight afterwards.
5. Open a pull request to `main` when the change is ready for review. CI
   runs the secret scan, checks the Xcode project, builds and runs the unit
   tests. Ram installs your build, tests it and merges.

The build number comes from App Store Connect automatically. Do not edit
`CURRENT_PROJECT_VERSION` or `MARKETING_VERSION`.

## Working without a Mac

- **Adding or removing files:** source folders are picked up by XcodeGen,
  but the generated `Tsundoku.xcodeproj` is committed. After adding,
  removing or renaming a file, or changing `project.yml`, the project must
  be regenerated with XcodeGen 2.45.3. Without a Mac, run the **Regenerate
  Xcode project** workflow on your branch from the Actions tab. It commits
  the regenerated project to your branch.
- **Compile errors:** the CI and TestFlight runs show compiler errors in the
  job log and the run summary. Push small commits so failures are easy to
  trace.
- **Seeing the UI:** you only see the app on your own device through
  TestFlight. You have an iPad, so ask Ram to check iPhone layouts: the app
  must work on both, and he tests iPhone first.
- **Tests:** add unit tests for policies, page math and state transitions
  in `TsundokuTests`. They run on every pull request.

## Testing against real data

TestFlight builds use the same bundle ID and iCloud container as Ram's
builds. Your build uses the real iCloud data for your Apple account and the
real Kavita servers you connect it to.

- Test against your own Kavita server where you can. If you use an account
  on Ram's server, avoid bulk or destructive changes, and restore any reading
  progress you change for testing.
- Keep SwiftData and CloudKit model changes additive (new optional fields or
  new models). Removing or renaming stored properties can break the stores
  on devices that move between builds. Ask Ram before changing a
  CloudKit-backed model: he has to deploy the schema to production in
  CloudKit Console, and that cannot be undone.
- Older TestFlight builds can be reinstalled, but moving back across a
  model change is risky.
