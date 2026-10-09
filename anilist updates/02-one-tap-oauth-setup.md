# 02 — One-tap AniList and MyAnimeList setup

Status: implementation brief
Dependency: complete or preserve the safety boundaries in `01-sync-safety-and-data-integrity.md`
Primary systems: app configuration, OAuth, tracker settings, Keychain

## Goal

Turn tracker connection into a normal “Connect AniList” or “Connect MyAnimeList” action. A TestFlight user should not need to visit a developer portal, create an OAuth application, copy a client ID, or understand callback URLs.

The app should ship public OAuth client identifiers as configuration. These identifiers are not secrets. Client secrets, authorization codes, and tokens must never be committed or displayed.

Read the repository-root `AGENTS.md` before implementing this brief.

## Current behavior

- `TrackerSettingsView` asks the user for a client ID before connecting.
- `TrackerOAuth.swift` builds the authorization flow using that configured ID.
- `TrackerSyncEngine` resolves values stored by `setClientID` and reports connection mainly from token presence.
- `Config/Personal.xcconfig` currently has empty AniList and MAL client-ID values.
- The callback scheme is based on `komgareader://oauth/...`; preserve compatibility unless both provider registrations and app configuration are deliberately migrated.
- Tests have historically written fake client IDs to the real synchronizable Keychain. Workstream 01 must remove that behavior.

## Required user experience

For each service, Settings should show one primary state and action:

- Not connected → `Connect AniList` / `Connect MyAnimeList`
- Connecting → disabled progress state with a cancel route where feasible
- Connected → account identity plus `Disconnect`
- Reconnect required → explanation plus `Reconnect`
- Temporarily unavailable → keep the account linked and offer retry

If a bundled client ID is present, do not show a required text field. A manual client-ID override may remain only under an Advanced disclosure, and only if there is a supported use case for self-built/debug installs.

The connection flow must return to Tsundoku, verify the account, persist credentials, and start the safe post-connect scan from workstream 03 without requiring another setup step.

## Configuration design

### Public client IDs

Add explicit build settings for both services and map them to Info.plist keys already consumed by the app, or introduce clearly named keys if necessary. Use the project generator as the source of truth:

- update `project.yml` first;
- regenerate `Tsundoku.xcodeproj` with XcodeGen;
- keep the checked-in project consistent;
- ensure Debug and Release both receive the intended values.

The archive must contain nonempty public client IDs. Choose a repository-appropriate source:

- a checked-in non-secret configuration file, if Ram wants the public IDs versioned; or
- an ignored personal/release configuration plus an explicit preflight failure when absent.

Do not silently produce a distributable Release build in which Connect is visible but unusable. Add a release preflight/check that reports missing IDs clearly. Do not print tokens or any future client secret.

### Resolution precedence

Preserve self-built installs without letting old accidental values shadow the app configuration forever. Use explicit precedence:

1. an intentional manual override marked as such;
2. the bundled build configuration;
3. not configured.

Do not treat every legacy Keychain value as an intentional override. Add a one-time migration that recognizes and removes known test placeholders such as `anilist-id` and `mal-id`. For other legacy values, preserve them but label them as a custom override and let the user reset to the app default.

Keep the production credential store injectable and the tests on an in-memory implementation.

## OAuth implementation requirements

### AniList

- Use the registered redirect URI and existing callback route.
- Use the supported authorization flow for a native client without embedding a client secret.
- Generate and validate an unguessable state value for each attempt.
- Accept the callback only for the service and attempt that initiated it.
- Reject missing, mismatched, replayed, or expired state.
- Parse provider error callbacks into a useful user-facing result.
- After receiving a token, make an authenticated identity request before declaring the account connected.
- Store the token only after the callback and identity response validate.

AniList tokens have a finite lifetime and no normal refresh-token path in this integration. Persist expiry if the response provides it, derive it safely when possible, and present reconnect-required before or after expiry rather than claiming the account is healthy from token presence alone.

### MyAnimeList

- Preserve PKCE and validate the returned state.
- Keep access and refresh tokens in the credential store.
- Preserve single-flight refresh so concurrent requests cannot race token rotation.
- Verify account identity after authorization and after a refresh that changes account state.
- Treat an invalid/revoked refresh token as reconnect-required, not generic offline failure.

### Shared flow behavior

- Prevent two simultaneous authorization attempts for the same service.
- Handle user cancellation as cancellation, not an error toast.
- Never log the authorization URL when it contains sensitive callback fragments or codes.
- Clear transient OAuth state on completion, cancellation, and relaunch.
- Disconnect must remove service tokens and account identity but should ask separately before removing series links. Do not silently delete useful link metadata.

## Files to inspect

- `project.yml`
- `Config/Personal.xcconfig` and any checked-in example/configuration files
- generated Info.plist build settings in the Xcode project
- `Tsundoku/Trackers/TrackerOAuth.swift`
- `Tsundoku/Services/TrackerSyncEngine.swift`
- `Tsundoku/Security/CredentialStore.swift`
- `Tsundoku/UI/TrackerSettingsView.swift`
- URL-routing code in the app entry point
- `TsundokuTests/TrackerOAuthTests.swift`

## Required tests

Add deterministic tests for:

- bundled client ID resolution;
- intentional override precedence and “reset to app default”;
- migration/removal of known test placeholder IDs;
- missing Release configuration producing a clear preflight failure;
- authorization URL query values and callback URLs for both services;
- unique state creation and exact state validation;
- rejection of wrong service, wrong state, replay, missing code/token, and expired attempt;
- cancellation without an error state;
- identity verification before “Connected”;
- AniList expiry becoming reconnect-required;
- MAL access-token refresh, refresh-token rotation, and invalid-refresh reconnect state;
- disconnect token cleanup while preserving or explicitly removing links according to the chosen action;
- no test touching the production Keychain.

Avoid assertions against real client IDs. Inject redacted fixtures.

## Simulator validation

Use the configured iPhone and, where layout differs, the 13-inch iPad simulator.

- Confirm Settings shows one connect button per service without a required client-ID field.
- Confirm the Advanced custom-ID UI is discoverable but visually subordinate, if retained.
- Exercise cancellation and a simulated callback error.
- Exercise a successful deterministic callback using a test transport or Debug-only test harness that contains no production bypass in the final source.
- Relaunch and verify the account state is restored and then actively checked.
- Confirm the native bottom tab bar and iPad Settings layout remain unchanged.

Real account authorization is part of workstream 06 and requires explicit live-test credentials/approval.

## Definition of done

- A normal TestFlight install can begin both OAuth flows with one tap and no copied client ID.
- The app never reports Connected solely because a token string exists.
- Custom/self-built configuration remains possible without cluttering the default flow.
- Focused OAuth/configuration tests and the complete suite pass.
- Generic Release simulator analysis is clean.
- A Release archive preflight proves both intended public IDs are present without exposing tokens or secrets.
- Add an `Integration/` note and update `AGENTS.md` when implementation is complete.

## Scope boundaries

Do not add a client secret to the iOS bundle. Do not create provider developer applications or alter their production registrations without explicit user authorization. This file does not authorize a TestFlight upload; follow the active request and root `AGENTS.md`.
