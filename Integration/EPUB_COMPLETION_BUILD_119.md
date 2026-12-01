# EPUB completion and version 1.2/build 119

Date: 2026-11-07, America/New_York.

Ram authorized fixing the pre-existing EPUB completion issue, committing the
change, merging `codex/ipad-landscape-spreads` into Forgejo main, and distributing
the next build through both TestFlight and public App Store review.

## Corrected behavior

EPUB checkpoint positions count sections, while the shared image checkpoint
initializer treated the last position as completion. Entering the final section
could therefore override the EPUB reader's `completed: false` and mark an entire
book read before its final text was finished. EPUB checkpoints now retain the
reader's explicit completion flag; image/PDF last-page inference is preserved.

The reader still completes at the end of the final rendered section. A deliberate
forward boundary also confirms completion when that section fits in one page or
spread and has no scroll range. Layout-only reports retain that confirmation;
subsequent deliberate reading/section changes clear it. Boundary checkpoints also
persist when offline. Initial open/reflow is silent and does not confirm completion.

Kavita's first-section raw-page-one sentinel is now restricted to multi-section
EPUBs. For a one-section book, raw page one means completion, so incomplete writes
use zero until explicitly finished. Kavita's unread/raw-zero semantics still limit
cross-device partial resume for such one-section books; this avoids falsely
reporting them as completed. Normal multi-section first-section resume is unchanged.

No migration rewrites existing provider progress or previously acknowledged
completion; the active provider remains authoritative.

## Apple upload correction

Apple's email reported ITMS-90186 and ITMS-90062 for version 1.1/build 118, after
Xcode's upload transport had succeeded. Publicly approved 1.1 is closed to new
binary submissions. `project.yml` and the generated project now give both app and
widget **version 1.2/build 119**. App Store Connect's signed-in browser session was
used to create the 1.2 draft, retain its approved phone/iPad screenshots and review
information, and save release notes for spreads and the completion fix.

## Validation

- Focused EPUB/Kavita/checkpoint suite: 103 passed, zero failures.
- Complete iPadOS 26.5 suite: 459 passed, zero failures, two credential-gated skips
  (461 tests; one also has dynamic parameter cases).
- New tests cover incomplete final/one-section checkpoints, explicit completion,
  JSON restoration, image completion compatibility, offline persistence, final
  boundary confirmation/reset, actual provider request payloads, and the
  one-section Kavita sentinel edge case.
- Live signed Debug iPad app used real Kavita Dune Messiah, chapter 244, section
  36 of 36. Original progress was captured before temporary regression setup.
  Opening and rotating the one-spread final section left the server response
  unchanged. Explicit Close retained raw page 35 of 36 and the XPath, rather than
  marking completion. Reopening and pressing Next recorded raw page 36 of 36.
  The expected no-next-book message appeared; Keep reading, rotation to portrait,
  and Close retained confirmed completion.
- Original Dune Messiah and the initially open Angels' Blood checkpoints were
  restored after stopping the app and independently verified by page/XPath
  readback. Audit timestamps and device-local history/statistics may reflect
  testing. No tracker account or tracker mutation was used.
- Full-resolution live reader proof: `Completion119/final-spread.png`.
- Complete iOS 27.1 iPhone Duo suite: 459 passed, zero failures, two credential-
  gated skips. Neither final complete simulator run required a timing retry.
- Final generic Release simulator analysis passed without diagnostics.
- The fix/release commit is `9179f6c`; Forgejo main was refreshed and the working
  branch was merged with commit `d340312`, then pushed. The merged runtime source
  tree exactly matches the tested branch.
- Archive `Build/Tsundoku-119.xcarchive` built from main. Both archived app and
  widget signatures verify and report version 1.2/build 119. After Ram restored
  Xcode Apple Account sign-in, distribution export succeeded. The exported IPA
  passed integrity, Apple Distribution app/widget signatures, production
  entitlements, disabled debug entitlement, matching versions and dSYM UUIDs,
  raster icons, and private-file checks. External TestFlight distribution remains
  enabled; no internal-testing-only restriction was used.

## Distribution

Xcode reported Upload succeeded at 21:44:37 EST on 2026-11-07 for version
1.2/build 119. App Store Connect then completed processing successfully, resolving
both version-train errors reported for build 118.

- Build ID: `a9a9b83e-a4a8-47d6-95ff-e9e27d51d955`.
- Existing Internal Testing Group and Kiran Only groups have build access.
- External group dokusha was added and submitted for beta review at 21:46 EST.
  Status: **Waiting for Review**. Automatic tester notification remains enabled.
- Version 1.2 has processed build 119 selected. Approved phone/iPad screenshots,
  review credentials, description, privacy information and ratings were retained;
  release notes describe spreads, rotation preservation, and the EPUB fix.
- Public App Store submission was accepted at 21:48 EST. Status:
  **Waiting for Review**. Submission ID: `043480e1-8597-42fb-98c5-0446dab98b2a`.
- Automatic release after approval and immediate release to all users are enabled.
  The build is submitted, not yet approved or publicly available.
- App Store Connect confirmation screenshots were removed from the repository
  on 2026-11-30 because they showed account details.

No additional sign-in or manual release action is currently required. Apple must
complete external beta review and public App Review before those audiences gain
access.
