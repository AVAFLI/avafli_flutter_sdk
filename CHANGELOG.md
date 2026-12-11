# Changelog

## 3.4.4 — 2026-12-11

- Fixed: a new player's name is no longer lost on first launch. The user profile passed to `Avafli.configure` (first name, last name, phone, the app's own user id) is now sent after device registration has finished, not in parallel with it. On a brand-new install there is no session until registration completes, so the profile sent alongside it got a 401 with nothing to refresh and the player showed up with no name until their next launch. Nothing the player sees changes.

## 3.4.3 — 2026-12-10

- Changed: every open names its build. `getActiveGiveaway` now sends `platformOS`, `sdkVersion` and `sdkPlatform: flutter` (daily claims add `sdkPlatform` too). The Avafli dashboard's "SDK version adoption" chart counts players who opened the SDK each week, with the Flutter SDK on its own line ("Flutter iOS 3.4.3"); builds before this one are counted from their check-ins only. Nothing the player sees changes; no new data about the player.

## 3.4.2 — 2026-12-10

- Added: drawer views are reported. The first time the giveaway drawer is on screen each day, the SDK tells the backend (`recordDrawerView`, fire-and-forget, nothing the player sees waits on it). This lets the Avafli and publisher dashboards separate players who opened the app with the SDK loaded, players who actually saw the drawer, and players who entered. Sent at most once per local day per device; the server also counts one view per player per day in the publisher's time zone. No new permissions, no new data about the player beyond the timestamp.

## 3.4.1 — 2026-12-08

- Fixed: the winner splash and the share line used the Day-1 capture strip's "Win a …" headline, so a winner saw "You've won: Win 15,000 GEMS" and shared "I just won Win 15,000 GEMS in …!". The splash now reads "You've won: 15,000 GEMS" / "You've won: A Trip to Italy" / "You've won: An iPhone 16" (cash keeps "$1,000.00 CASH PRIZE"), and the share line reads "I just won a $500 Amazon Gift Card in …!" / "I just won $1,000.00 in cash in …!". A prize description that itself starts with "Win " no longer doubles the word on the capture strip.

## 3.4.0 — 2026-12-08

- Added: haptic feedback in the drawer. Buttons, links and icon buttons give a light tap, the consent checkboxes click, an accepted email or code and a sent prize claim pulse, a wrong code or a failed submit buzzes, and the day's entries landing on the dashboard plays a short two-beat pattern. Uses the platform's standard feedback (`HapticFeedback`) on iOS and Android; a no-op elsewhere. New `AvafliOptions.hapticsEnabled` (default `true`) turns it all off.
- Added: a "Paste code" link under the code field on the check-your-email screen, shown when the clipboard holds text (checked when the screen opens and when the app comes back to the foreground). It reads the clipboard, takes the six-digit code out of whatever was copied — "Your code is 123 456" works — fills the field and checks it. When there is no code on the clipboard a short note says so.
- Changed: the code field asks for the numeric keyboard with a Done key, takes digits only, sits in an `AutofillGroup` with the one-time-code hint and has focus as soon as the screen opens, so the keyboard's code suggestion is there without a tap. A code pasted straight into the field as "123 456" lands as 123456 and is checked at once. A code is checked once when the sixth digit arrives.
- Changed: while a code is being checked the VERIFY button dims, shows a spinner beside "CHECKING…" and ignores taps; the field keeps focus and the keyboard but takes no edits; "Send a new code" is dimmed and disabled while a check or a resend is in flight. A wrong, expired or exhausted code clears the digits so the next attempt starts fresh — the error line stays.

## 3.3.11 — 2026-12-08

- Changed: one drawer height rule for every screen. The drawer is as tall as its content, capped at 90% of the screen, on every screen now — the loading skeleton, the email form, the check-your-email code screen, the dashboard, How it works and the status screens (nothing to show / region / session expired, which sit on a 300pt floor so they read as a drawer, not a strip). 3.3.5 and 3.3.9 had moved the dashboard and How it works over one at a time; the email form and the code screen were still full-height drawers with a void under the button. The legal lines (Official Rules, Privacy Policy, Powered by) now sit a few points under the form on the email and code screens instead of being pinned to the bottom of a full-height sheet. The winner-claim flow keeps its fixed 90% drawer (its sliding pages and layered art need a definite height). Mirrors web SDK 3.3.11.
- Changed: the drawer animates between heights when the screen changes (320 ms, ease-out) instead of snapping; off when the platform asks for reduced motion (`MediaQuery.disableAnimations`). The slide-in is unchanged.
- Changed: keyboard behaviour on the email and code screens. While a field has focus the drawer grows towards its cap and the focused field, checkboxes and button scroll clear of the keyboard, as before; when the keyboard closes the drawer returns to its content height.
- 3.3.10 was skipped so the version number lines up with the web SDK.

## 3.3.9 — 2026-12-08

- Added: `hidePrizeHeadline` on `Giveaway`. When a prize image already carries the prize text, Avafli flags it in the admin and the served giveaway carries `hidePrizeHeadline: true`; the dashboard prize card then shows the stats strip and the whole 3:1 image with no "Win …" headline band under it. No API change and nothing for the host app to do. The flag is only honoured with a `prizeImageUrl`, and the headline is always kept when a shared-giveaway sponsor line has to show in it. The bundled default art is unchanged. Mirrors web SDK 3.3.8.
- Changed: the How it works screen sits on the same gunmetal as the dashboard (it was the near-black panel colour), and its drawer is sized to its content like the dashboard has been since 3.3.5 — header, strip, three steps, tagline and button — instead of always 90% of the screen; a short screen still gets the 90% cap and scrolls. In visit mode, step 1 now reads "…entries instantly. Every visit after that earns you more.", step 3 is titled "KEEP COMING BACK" and the button reads "GOT IT - START EARNING"; daily mode copy is unchanged. Mirrors web SDK 3.3.9.
- 3.3.8 was skipped so the version number lines up with the web SDK.

## 3.3.7 — 2026-12-07

- Changed: the attribution line under the legal links on the entry form now reads “Powered by © <year> AVAFLI, LLC” (the year is computed at runtime), matching the website footer. Was “Powered by © Avafli”. No API change.

## 3.3.6 — 2026-12-07

- Added: `publisherUserId` on device registration. `AvafliUser.id` is now sent to the backend as `publisherUserId` with `registerDevice` (it already rode on the email and profile submissions). The backend stamps it as `pub_user_id` and uses it as the fallback lookup when the device fingerprint misses, so a player your app already knows who shows up on a new device resolves to their existing Avafli account — streak, entries and email — instead of starting over as a Day-1 stranger. New `AvafliUser.publisherUserId` says exactly what is sent: the trimmed id, or null for `AvafliUser.guest`, a blank id and the SDK's own minted guest ids (`avafli_guest_…` / `winr_guest_…`). When it is null the field is omitted and the request is byte-for-byte what 3.3.5 sent. Brings Flutter level with iOS 3.3.5, Android 3.3.5 and web 3.3.6.
- Fixed: `AvafliRequestDefaults.sdkVersion` defaulted to 3.3.0 until `configure()` overwrote it; it now matches the package version.
- Docs: README and dartdoc explain what `AvafliUser.id` buys (cross-device recognition); stale "in 3.3.1" qualifiers updated; CHANGELOG entries dated.

## 3.3.5 — 2026-12-04

- Fixed: the dashboard drawer is content-sized. It was a fixed 90% of the screen, which left a void under the legal links on tall phones and scrolled GOT IT below the fold on short ones. The dashboard drawer is now exactly header + prize card + rail + come-back bar + footer, capped at 90% of the screen; when the screen is shorter the body scrolls and GOT IT stays pinned. The capture and claim screens keep the fixed drawer they are designed around.

## 3.3.4 — 2026-12-04

- Fixed: a publisher's prize image is shown whole. The prize card drew the stats strip over the top of the art and the prize headline over its bottom, so a banner with its own title lost most of it. With a `prizeImageUrl` the card now stacks the stats strip, the image at 3:1 with nothing over it (a 3:1 banner fits exactly; other shapes are cropped to the centre), then the headline and value line in a black band below. The bundled default art keeps the full-bleed overlay design. Mirrors web SDK 3.3.3.
- Fixed: no "a" before a count in the prize headline — "5,000 Gems" reads "Win 5,000 Gems", not "Win a 5,000 Gems"; a description that already starts with an article gets no second one.

## 3.3.3 — 2026-11-13

- Removed (**breaking** for any app that called it): `Avafli.optOut()`. A host app can no longer erase a person's Avafli data on their behalf. The only deletion path is the person's own "Delete my data and stop participating" action on the Privacy Policy screen inside the experience, which still performs the same identity-wide erasure, silences the drawer on that device, and allows a rejoin as a brand-new participant after 24 hours (`optedOutUntil` handling unchanged). If your app called `optOut()` from its own delete-account flow, remove the call; there is nothing to replace it with and nothing else for the host app to do.

## 3.3.2 — 2026-11-13

- Docs only: README rewritten against the current API — complete runnable configure example with `MaterialApp(navigatorKey: Avafli.navigatorKey)`, the existing-navigator-key / GetX / GoRouter / auto_route variants, hold/release, requirements, push, analytics events as emitted, claim window, error reference. The package no longer ships the stray `ios/` Runner project. No code changes.

## 3.3.1 — 2026-11-13

- Changed: `registerDevice` now sends `sdkPlatform: "flutter"` alongside `platformOS`, so Avafli's admin counts Flutter installs as "Flutter (iOS)" / "Flutter (Android)" and compares them with the pub.dev release instead of the native SDK tags. No behaviour change in the app; nothing for the host app to do.

## 3.3.0 — 2026-11-13

- Added: shared giveaway sponsor disclosure. The giveaway payload (`registerDevice` → `giveaway`, `getActiveGiveaway`) may now carry `scope: "network"` and `sponsorDisclosure` (e.g. "Sponsored by Avafli LLC") when the publisher has opted into the shared giveaway — one shared prize pool across many apps with Avafli LLC as Sponsor of Record. The SDK shows the sponsor line as a small muted line directly under the prize wherever the prize is presented: the Day-1 email-capture prize strip, the dashboard prize card (auto-open and `Avafli.present()`), and the winner splash. Both fields are exposed on `Giveaway` (`scope`, `sponsorDisclosure`, `isNetworkGiveaway`). No change for exclusive giveaways — with the field absent nothing renders and the layout is identical to 3.2.2. Nothing for the host app to do.
- Winner splash and claim screens show the sponsor line from the claim block. The `prizeClaim` block may carry `scope` and `sponsorDisclosure` for a shared giveaway (exposed on `PrizeClaimBlock`, with `isNetworkGiveaway`); the winner splash reads it from there, since the draw clears the network pointer and a winner usually opens the app with no served giveaway. The served giveaway's line remains a fallback only when the block has none.

## 3.2.2 — 2026-09-29

- Fixed: a device whose account was deleted or reset on the server (data erasure, a database reset, a record that went away) is no longer stuck on a Day-1 dashboard that never advances. The SDK cached the "email submitted" flag, the streak snapshot and the claimed-today stamp and never re-checked them, so after the server minted a fresh user for the device it skipped email capture and auto-claimed; the backend refused every claim with "email required" and nothing was ever recorded (Skape, Oct 2026). Now the server's answer wins: a `registerDevice` that reports `isNewUser: true` drops those cached flags and any queued claim retry (a genuine first install has nothing to drop), a `registerDevice` or status call that reports `emailConsentStatus: false` with no parked adoption drops the email flag, and a claim refused with `AvafliError.emailRequired` drops the flag and takes the drawer to email capture at once, whose Day-1 path claims right after the submit. Older backends that omit these fields leave local state alone. Mirrors web 3.1.10 / 3.1.11. Nothing for the host app to do.
- Added: `RegisterDeviceResponse.emailConsentStatus` (the backend has always sent it).

## 3.2.1 — 2026-09-29

- Fixed: a request the platform refuses because no server instance is free (HTTP 429 or 5xx with a plain-text, HTML or empty body — Cloud Run's "no available instance" while instances warm up, typically 10–30 s) is retried automatically before anything is surfaced: four retries on a full-jitter backoff (1 s, 2 s, 4 s, 8 s base, 250 ms floor, ≈15 s worst case), a `Retry-After` header honoured up to 10 s, each retry logged at debug level with status, attempt and delay. Only an exhausted run reaches the host app, as the same `AvafliError.serverError` a 5xx has always been. The offline queue still does not replay it (the server answered; it was just busy).
- Changed: a 429 that IS a backend answer (a callable `RESOURCE_EXHAUSTED` from one of our own rate limiters) is no longer mapped to `networkError` and put through the backoff — it surfaces at once with the backend's message. Resend cooldowns and every other structured rejection are unchanged.
- Added: `AvafliException.retryable` (default false; true only for the infrastructure refusal above), plus `statusCode` and `retryAfter` on that error.

## 3.2.0 — 2026-09-29

- Added: prize claims now start with an email-ownership step. When the backend's `prizeClaim.verification.required` is true, the winner splash's CONTINUE opens a code screen — "Enter the 6-digit code we sent to {masked email}" — before the claim form; people whose inbox is already proven go straight to the form. The screen paints at once and then calls the idempotent `sendClaimVerificationCode`; "Send a new code" is locked behind a live countdown; a wrong code shows the tries left and clears the field; an expired or used-up code is replaced by the backend and the screen says so; every failure is inline with a next action (retry, new code, or info@avafli.com). All state lives on the server — nothing about the step is stored on the device, so closing the drawer, killing the app or switching device resumes where the person was. `submitPrizeClaim` now sends `supportsClaimVerification: true`; if it is answered with `claim_verification_required`, the person is taken through the code and returned to the review screen with everything they typed (photo included). With no `verification` block (older backend, or the platform flag off) the flow is exactly as before. Nothing for the host app to do.
- Added: `AvafliException.details` / `.reason` — the backend's structured error payload (`error.details` of the callable envelope). Errors that carry a machine-readable `reason` are surfaced as-is and are never put through the token-refresh or backoff retries. Errors without one behave as before.
- Fixed: winners can always reopen a pending claim. The auto-open gated on the once-a-day mark alone, so a winner who closed the drawer could not get back to their claim until the next calendar day. While the latest `registerDevice` / `getActiveGiveaway` response carries `prizeClaim.status == "pending"`, the auto-open bypasses the once-a-day mark, the unregistered impression cap (and counts no impression) and the `returningUsersOnly` mode (client and server). It still respects `holdAutoOpen()`, the opt-out, a suspended publisher, the server kill switch and mode `never` — a publisher on `never` owns the timing and opens the winner flow with `Avafli.present()`, which lands on the winner splash. So it is not a nag, it opens on every cold start and on an app-foreground only if 30 minutes have passed since the last such open (its own stamp, `winr_last_claim_auto_present_<bundleId>`; the daily mark is not reused). Once the claim is submitted — or turns out to be unavailable (not the winner, already submitted, window expired) — the normal once-a-day rules apply again; the drawer's own status calls keep that flag current.
- Fixed: a winner with no active giveaway can reach their claim. A giveaway has ended by the time its winner is drawn, so the backend answers `{ giveaway: null, prizeClaim: {...} }` — and the auto-open and `Avafli.present()` both declined on the missing giveaway. With a pending claim they now open, straight onto the winner splash (the drawer waits for its status call rather than painting a cached dashboard of the ended giveaway). The winner flow runs on the `prizeClaim` block alone; leaving it — close, the confirmation's RETURN TO APP, or a claim that turns out unavailable — closes the drawer, never onto a dashboard or an empty state. No pending claim and no giveaway: unchanged.
- Changed: "Delete my data" blocks the email and the device for 24 hours instead of forever. The SDK stores when the block lifts (`optedOutUntil` from the backend, or the deletion's moment + 24 h; an opt-out cached by an older build counts 24 h from its first run on this version). Until then nothing changes: no presentation, `present()` resolves `false`. On the first `configure()` or app-foreground after it, the SDK clears the opt-out and the old session (tokens, user id, email-submitted flag, cached giveaway / streak / claimed-today state, the once-a-day auto-open mark, the pending-claim auto-open stamp, the unregistered impression counter, the adoption-code stamp, queued offline retries) and registers again — the person is a brand-new participant and sees the normal email-capture flow. If the backend still reports the block, the SDK adopts its time and tries again after it, never in a loop.
- Changed: the delete confirmation now reads "This permanently erases your information and ends your participation. Entries and streaks are forfeited and cannot be restored. You can join again as a new participant after 24 hours."
- Changed: the 6-digit code field (all three code screens) accepts digits only, so a pasted "123 456" lands as the full code.

## 3.1.7 — 2026-09-24

- Added: publisher presentation control. `AvafliConfiguration.autoOpen` (`AvafliAutoOpen.always` — the default, unchanged — / `returningUsersOnly` / `never`) decides when the drawer opens on its own; `Avafli.present()` opens it on demand (after onboarding, from a button). The server can set `sdkConfig.experience.autoOpenMode` too; the more restrictive of the two applies, and the existing `autoOpenEnabled` kill switch still wins. Device registration (the DAU/MAU heartbeat) runs on `configure()` in every mode; only presentation changes. `holdAutoOpen()` / `releaseAutoOpen()` are unchanged.
- Fixed: cold open after days away no longer loses the day's drawer to a dead session token. The network client now refreshes a token whose JWT `exp` is past (or within 60 s) before sending, shares ONE in-flight refresh across concurrent callers instead of racing `refreshToken` with the same refresh token, and a launch whose registration / giveaway refresh died on the network is re-run on the next app-foreground (nothing is burned on the failed boot: no once-a-day mark, no impression).
- Fixed: `Avafli.sdkVersion` (sent to the backend and in the User-Agent) reported 3.1.5 since the 3.1.6 release.

## 3.1.6 — 2026-09-06

- Fixed: a device with an unfinished cross-device link (typed an email that already belongs to another device, never entered the 6-digit code) now opens straight onto the code screen, before the network round-trips and regardless of the local consent flag. Previously a cached dashboard could paint first — and once the backend had echoed the shell user's consent, later opens skipped the code screen entirely and claimed on the wrong record.
- Fixed: that code is re-sent at most once every 10 minutes across opens; "Send a new code" still always sends.

## 3.1.5 — 2026-09-04

- Fixed: a long physical-prize name on the Day 2+ prize card now shrinks to fit two lines (iOS `minimumScaleFactor` parity) instead of being cut off with an ellipsis.

## 3.1.4 — 2026-09-04

- Fixed: the email-capture screen's age-gate and marketing-consent checkboxes are full-width, start-aligned rows (iOS/Android/web parity) — the short age-gate line no longer floats to the centre while the wrapping marketing line hugs the left edge.

## 3.1.3 — 2026-09-04

- Fixed: the bottom banner's "You're on a roll" → "Come back tomorrow" handoff no longer paints both messages on top of each other. The outgoing slide now runs the spring in forward time (iOS parity); a widget test guards the transition frame by frame.
- Fixed: the come-back copy wraps inside the bar at large accessibility text sizes instead of overflowing.

## 3.1.2 — 2026-09-03

- Fixed: terminal backend rejections (giveaway ended mid-session, upgrade required, opt-out) no longer show "Check your connection" with a dead-end TRY AGAIN — the drawer settles to the truthful state. Transport and 5xx failures keep the retry notice.
- Fixed: the confirmed-non-US geo rejection now routes to the geo-blocked screen instead of a token-refresh loop ending in a bogus connection error.
- Fixed: the HTTP User-Agent no longer reports v3.0.0.

## 3.1.1 — 2026-09-02

### Added

- **Photo claim step (iOS parity):** "SHOW OFF YOUR WIN!" is back as step 3 of the prize-claim form — the flow reads STEP 1 OF 3 again, matching iOS `AvafliV2ClaimStep3`. The optional photo is picked via the first-party `image_picker` plugin (new dependency, current major `^1.2.0`): UPLOAD PHOTO opens the library, TAKE PHOTO prefers the camera and falls back to the library when unavailable (simulator), a completed pick that returns nothing clears the photo (identical to iOS `attach(nil)`). The image is downscaled to a ≤1200px long edge at JPEG quality 85 (the same output iOS's `AvafliClaimPhoto` pipeline produces), capped at 5MB, and rides the existing `submitPrizeClaim` `photoBase64` field.

### Changed (visual parity with iOS)

- **Brand glyphs replace every Material stand-in:** the flame, entry ticket (with its −25° rotation), calendar, envelope, streak-tile lock, header/modal/legal close X, winner-banner "+", and DAILY PROGRESS pointer wedge now render the exact vectors from the iOS asset catalog (`avafli-*.svg` + `winner-plus.svg`), drawn by the in-repo SVG path renderer (`AvafliV2BrandIcon`) — no new dependency, no raster assets. Baked asset fill-opacities (mail 0.4, lock 0.5) are preserved under the tint exactly as iOS's template rendering does. The winner-splash shield is now half-filled (iOS `shield.lefthalf.filled`), and the confirmation's envelope sits in the accent ring tinted accent, ring 1.5pt (was white in a 2pt ring).
- **Winner-card serif:** the OFFICIAL WINNER keepsake name renders in bundled Source Serif 4 Black (OFL) instead of the platform Georgia fallback — matching iOS's `.serif` + `.black` (New York Black) look on every device.
- **Checkbox metrics:** the capture screen's age-gate/marketing checkboxes are 20×20 with a 12pt check (were 22×22/16), unchecked border accent-80%, contrast cut at luminance 0.6; the review consent check is 13pt (was 15) — all matching iOS.
- **Wordmark fallback:** the no-logo header wordmark is title-case "Avafli" Inter-Black 28 (was all-caps), matching iOS.
- **Spring motion:** the drawer slide-up/down, winner-modal pop, and come-back-bar toast↔pitch carousel now run real `SpringSimulation` physics matched to iOS's `.spring(response:dampingFraction:)` values (0.45/0.9, 0.4/0.8, 0.5/0.85) via a new `AvafliV2SpringCurve` — no new dependency; durations equal each spring's settling time.

### Fixed

- Keyboard interaction audit across every input screen (email capture, adoption/new-address OTP code entry, prize-claim form, share-story textarea): a new shared `AvafliV2KeyboardDismiss` helper wraps each input screen so a drag on the scrollable or a tap on empty space naturally closes the keyboard (equivalent to `ScrollViewKeyboardDismissBehavior.onDrag`, implemented via scroll notifications because the package's minimum Flutter 3.24 predates `SingleChildScrollView.keyboardDismissBehavior`). Programmatic ensure-visible scrolls never dismiss. The existing guarantees — focused fields scroll clear of the keyboard via `AvafliV2EnsureVisible`, autocomplete suggestions surface above it, and viewInsets bottom padding keeps CTAs/legal footers reachable — are now locked in by widget tests (`test/v2_keyboard_interaction_test.dart`) that simulate an open keyboard.
- Copy: "part of a Avafli streak" → "part of an Avafli streak" on the code-entry screen (plus two doc/test-name article fixes).

## 3.1.0 — 2026-09-01

### Added

- Offline resilience: same-day automatic retry of registration/claims on connectivity regain; offline analytics event buffering. A NETWORK-class (transport) failure of `registerDevice` or `claimDailyEntries` — never a backend rejection — persists a pending intent and retries it automatically on app resume, next launch, and a capped exponential backoff (hard max 5 attempts per session). Flutter cannot observe connectivity without a new plugin dependency (none was added), so resume + backoff stand in for the connectivity-regain trigger the other SDKs have. The intent is dropped when its local calendar day ends — cross-midnight replay is deliberately out of scope (server-authoritative day windows). Duplicate retries are safe: the backend dedups daily claims and an "already claimed" answer is treated as success. Publisher analytics events emitted while offline are buffered (bounded ring of 100, persisted) and flushed on reconnect / next launch carrying their original timestamps (`original_timestamp` / `original_timestamp_ms`). No new UI — an open experience reconciles through the existing load path when a queued claim lands.

## 3.0.3 — 2026-09-01

### Changed
- The "WE HAVE A WINNER!" dashboard banner is now server-flag-gated and DEFAULT HIDDEN: it renders only when `sdkConfig.experience.winnerBannerEnabled` is exactly `true` (absent/false/null hide it). The banner is the winner-feed modal's only entry point, so the flag hides the feed with it (Aug 31 GTM decision — keeps GOT IT above the fold; the admin enables it per publisher).

### Docs
- README and docs now show the current API key prefixes (`avafli_test_` / `avafli_live_`).
- README and pubspec drop the rename-era "Formerly winr_flutter_sdk" callout and migration section (the 3.0.0 CHANGELOG entry keeps the migration table).

## 3.0.2 — 2026-08-31

### Changed
- Legal pages now load from sdk.avafli.com; no winrmedia.com references remain.

## 3.0.1 — 2026-08-28

### Fixed
- Legal-webview RETRY pill now uses the publisher accent color (was hardcoded blue).

### Verified
- Streak data flow audited against the server contract — no changes needed (header, tiles, and come-back bar already render from server truth).

## 3.0.0 — 2026-08-25

**Full brand rename: WINR → Avafli.** This release renames the package, its
entrypoint, and the entire public API. It is published as the NEW pub.dev
package `avafli_sdk`; the old `winr_flutter_sdk` listing will be marked
discontinued (with `avafli_sdk` as its replacement) and receives no further
updates. No feature or behavior changes beyond the rename.

### Migration

| Before (winr_flutter_sdk 2.9.x) | After (avafli_sdk 3.x) |
| --- | --- |
| `winr_flutter_sdk: ^2.9.5` in `pubspec.yaml` dependencies | `avafli_sdk: ^3.0.0` |
| `import 'package:winr_flutter_sdk/winr_flutter_sdk.dart';` | `import 'package:avafli_sdk/avafli_sdk.dart';` |
| `WINR.configure(...)`, `WINR.navigatorKey`, `WINR.holdAutoOpen()` / `WINR.releaseAutoOpen()`, `WINR.optOut()`, `WINR.registerPushToken` | `Avafli.` equivalents |
| `WINRConfiguration`, `WINRUser`, `WINROptions`, `WINREnvironment` | `AvafliConfiguration`, `AvafliUser`, `AvafliOptions`, `AvafliEnvironment` |
| `WINRError`, `WINRException` | `AvafliError`, `AvafliException` |
| `WINRPushNotificationManager.instance` | `AvafliPushNotificationManager.instance` |
| `WINRBranding` | `AvafliBranding` |
| Internal `winr_*.dart` / `winr_v2_*.dart` files, `WINRV2*` classes | `avafli_*.dart` / `avafli_v2_*.dart`, `AvafliV2*` |
| Analytics event names `winr_*` (`winr_sdk_configured`, `winr_daily_entry_claimed`, `winr_experience_presented`, …) | `avafli_*` (`avafli_sdk_configured`, `avafli_daily_entry_claimed`, `avafli_experience_presented`, …) — matching iOS/Android/web 3.0; update adapter filters and dashboards keyed on the old names |
| Guest ids minted as `winr_guest_…` | NEW mints are `avafli_guest_…`; ids already stored on a device are returned verbatim — stored identities are never rewritten (and the storage key is unchanged) |

`Avafli.sdkVersion` (and the request-metadata default) now report `3.0.0`.

### Deliberately unchanged — compatibility

- **API keys**: the `winr_live_…` / `winr_test_…` key formats are issued by the
  backend and keep working as-is.
- **Legal webview URLs stay on winrmedia.com** (`https://winrmedia.com/sdk/privacy`
  et al.) — the hosted legal surface has not moved.
- **Delete bridge accepts both schemes**: the privacy page's Delete-my-data
  bridge is intercepted as `winr://delete` (what the hosted page emits today)
  AND `avafli://delete` (the canonical 3.0 scheme), so the page can migrate
  schemes without stranding either SDK generation.
- **On-device state survives the upgrade**: secure-storage keychain account
  (`winr_flutter_sdk`), token/streak storage keys (`winr_*`), and the
  per-bundle SharedPreferences bookkeeping keys are unchanged — upgraded users
  keep their session, streak, and opt-out state.

### User-visible branding

- All user-facing "WINR" copy now reads Avafli: the fallback header wordmark
  (AVAFLI), "Powered by © Avafli", the delete-my-data confirmation copy, error
  messages, and log/analytics console tags.
- Share-link UTM tagging now appends `utm_medium=avafli_share` (was
  `winr_share`) — update any campaign filters keyed on the old value.

## 2.9.5 — 2026-08-18

- **Delete confirmation now presents over the experience after the webview
  closes, matching iOS**: on `winr://delete` the privacy webview pops FIRST,
  then the destructive delete-my-data confirmation presents over the SDK
  drawer — cancel returns to the SDK screen the user came from, not the
  privacy page. Success behavior is unchanged (the deleted copy holds a
  beat, then the whole experience dismisses).
- **Removed the redundant "Privacy choices" link** from the how-it-works
  fine print — the legal-links rows and the capture screen's inline Privacy
  Policy links keep the delete path findable.

## 2.9.4 — 2026-08-18

- **Legal documents open in-app**: Official Rules and the Privacy Policy now
  open inside the experience in a gunmetal legal webview (slim title + X
  header, thin load-progress strip, honest offline state with RETRY) instead
  of bouncing out to the external browser — every legal entry point routes
  there: the capture screen's inline Rules/Privacy spans, the
  dashboard/code-entry "OFFICIAL RULES • PRIVACY POLICY" rows, and the
  how-it-works fine print. The winner share screen's social launches still
  open externally (that's the point of a share). Adds the SDK's ONE new
  dependency: `webview_flutter` (the flutter.dev first-party plugin).
- **"Delete my data" moved inside the privacy page**: the privacy policy
  loads with `?app=1`, under which winrmedia.com/sdk/privacy renders a
  Delete-my-data section; tapping it navigates `winr://delete`, which the
  webview intercepts and hands to the SDK's existing destructive
  confirmation + authenticated erasure (`WINR.optOut`) — same honest
  success/failure states, then the whole experience dismisses. The native
  "Privacy choices" screen is gone; the how-it-works "Privacy choices" fine
  print now opens the privacy webview directly. Unknown `winr://` verbs from
  a newer page build degrade to a dead tap, never a webview error page.
- **Share-link UTM tagging** — when the publisher's `shareUrl` is included
  in a share action, the SDK appends `utm_source={network}&utm_medium=winr_share`
  ({network} = x | facebook | instagram | snapchat | tiktok, per the tapped
  button; clipboard-fallback paths keep their network's value). Built with
  `Uri.replace` so URLs with existing query strings extend correctly, and a
  shareUrl that already carries a `utm_source` param is left untouched
  (publisher tagging wins). Share-text URLs only — nothing else changes.

## 2.9.3 — 2026-08-17

- **Claim review slimmed to Joe's updated frame**: the "By submitting you
  agree to…" sentence and its Official Rules / Privacy Policy links were
  removed from the claim review screen entirely — the screen now keeps only
  the optional likeness checkbox, SUBMIT, and the secure-note. (The capture
  screen's legal sentence and the dashboard/how-it-works legal rows are
  unchanged.)
- **Likeness consent names the publisher**: when the server-fed
  `WinrSdkConfig.appName` is present (the same source the share line uses)
  the checkbox reads "I authorize {name} and its promotional partners to use
  my name, city, profile photo, and likeness for winner announcements and
  promotional purposes. (Optional)"; without it the generic wording is
  unchanged.
- **Winner splash celebration**: the one-shot confetti-burst (the same
  machinery as the Day-2+ streak tile's reveal beat) now explodes over the
  trophy art the moment the splash appears — non-blocking, and removes
  itself when done — with a gold drifting confetti field over the art
  beneath it.
- **Claim confirmation matches Joe's frame**: the confirmation screen now
  celebrates on appearance (gold confetti drift + the same one-shot burst as
  the splash, both non-blocking); the "3-5 Business Days" card is a solid
  gunmetal card with a subtle border and an accent-stroked envelope circle;
  and the winner card's OFFICIAL / WINNER labels render in the publisher's
  primary accent instead of fixed gold. No accent color is ever hardcoded —
  everything derives from the server-fed branding primary.
- **Top glow fully retired**: the accent-blue radial top glow (dropped from
  the capture screen in 2.9.0) is now gone from every screen — the unused
  `WINRV2TopGlow` widget was deleted, and the 6-digit code-entry screen
  (cross-device adoption + email verification) moved off its near-black
  charcoal onto the same flat gunmetal drawer surface as capture and the
  dashboard. The gold-sparkle prize art on the winner-flow screens is
  untouched.
- **Capture screen brand accents**: in "VISIT. EARN. WIN." the word "EARN."
  now renders in the publisher's primary brand color (the same branding
  primary the CTAs use); VISIT. / WIN. stay white. Both capture checkboxes
  (18+ age gate, marketing consent) are tinted the primary too — checked is
  a primary fill with a contrasting check, unchecked a primary-tinted
  border — replacing the old white system-glyph boxes.

## 2.9.2 — 2026-08-14

- **Single legal instance on email capture**: the capture screen's legal
  sentence now carries underlined, tappable "Official Rules" and "Privacy
  Policy" spans (opening the publisher's rules URL externally, exactly as the
  old links row did), and the separate "OFFICIAL RULES • PRIVACY POLICY" row
  was removed from that screen only — other screens keep theirs. The
  "Powered by © WINR Media" line remains.
- **Bottom-anchored capture footer**: the legal sentence and powered-by line
  now anchor to the bottom of the capture screen instead of sitting directly
  under the CTA; on short screens or with the keyboard up the layout degrades
  to normal scrolling with a guaranteed minimum gap below the button.
- **Privacy Policy links open the real policy**: every "Privacy Policy"
  link/span (capture sentence, dashboard and how-it-works legal rows, claim
  consent text, privacy-choices screen) previously opened the publisher's
  rules URL because no privacy URL existed in config. They now open
  https://winrmedia.com/sdk/privacy (new `winrV2PrivacyPolicyUrl` constant,
  mirroring iOS `WINRConstants.privacyURL`). "Official Rules" links keep
  `rulesUrl`.

## 2.9.1 — 2026-08-14

- **Official share icons**: the share screen's social row (Instagram /
  Facebook / X / Snapchat / TikTok) now draws the official WINR brand set —
  the Figma 48×48 white-fill glyphs, rendered in-code from their SVG path
  data via a new dependency-free path painter — replacing the previous
  hand-approximated glyphs. Button sizing and behavior are unchanged.

## 2.9.0 — 2026-08-14

Keyboard-safe forms, a flatter capture screen, a streamlined claim review, a
post-submit share step, a dedicated privacy-choices surface, and adoption
re-entry.

- **Keyboard-safe forms**: every SDK text input (email capture, 6-digit code
  entry, claim fields, share-step story) now ensures the focused field is
  scrolled into view after the keyboard settles, and form scrollables gained
  IME-aware (`viewInsets`) bottom padding — fields are never hidden behind the
  keyboard, even in hosts that don't resize for it.
- **Flat capture background**: the capture screen's accent-blue radial glow is
  replaced with the streak dashboard's flat gunmetal surface for a consistent
  look across the experience.
- **Streamlined claim review**: the accuracy and rules checkboxes are gone
  (rules/privacy remain as tappable links); the only checkbox left is the
  likeness/promo one — optional, unchecked by default, and never gating
  SUBMIT. An explicit `promoConsentGranted` boolean now always rides
  `submitPrizeClaim`.
- **Share step after submit**: the claim form is now 2 steps + review; on
  successful submission a celebration/share screen appears. The winner-story
  textarea lives there and is delivered via the new `attachClaimStory`
  callable (fire-and-forget with one retry, sent exactly once on CONTINUE or
  close) — closing the screen loses nothing.
- **Share actions**: X opens a tweet intent with a prefilled winner line (plus
  the publisher `shareUrl` when configured); Facebook uses the sharer with
  `shareUrl`; Instagram/Snapchat/TikTok (and Facebook without a `shareUrl`)
  copy the winner line to the clipboard with a "Copied — paste it in your
  post" confirmation.
- **Publisher config**: new optional `sdkConfig` fields `shareUrl` and
  `appName`, both null-safe against current production responses.
- **Address autocomplete**: when the backend ships `sdkConfig.placesApiKey`,
  the claim form's Street Address field suggests US addresses via the Google
  Places API (New) — debounced typing shows up to five suggestions (with the
  required "powered by Google" attribution) styled to the V2 dark UI; tapping
  one fills street/city/state/zip, all still hand-editable. Uses the SDK's
  existing `package:http` stack (no new dependencies), stays visible above
  the keyboard, dismisses on outside tap or back, and every failure degrades
  silently to plain typing — autocomplete never blocks entry. No key → the
  field behaves exactly as before.
- **Zip field fix**: the fixed-width zip column was clipping five-digit codes;
  the state/zip row now flex-shares the width with relaxed inner padding.
- **Privacy choices**: DELETE MY DATA moved off "How it works" onto a
  dedicated privacy-choices surface (privacy-policy link + the existing
  delete-my-data confirmation flow); the how-it-works link now opens it.
- **Adoption re-entry**: when register/status responses report a pending
  adoption, the new `restageAdoption` callable re-shows the 6-digit code
  screen with "pick up where you left off" copy; resends re-stage the code,
  success clears the cached flag, and failures fall back to email capture.

## 2.8.2 — 2026-08-14

- `flutter_secure_storage` floor raised to v10 and the removed `encryptedSharedPreferences` flag dropped (Android encryption is always on in v10+; the flag's removal in v11 broke compilation under latest-dependency analysis and zeroed the pub.dev score). Values written by older versions migrate automatically.

## 2.8.1 — 2026-08-13

- Theme isolation: the experience no longer inherits the host app's `InputDecorationTheme`. A host with filled/rounded inputs was painting a second white pill inside the SDK's code-entry box (and could distort any SDK text field).

## 2.8.0 — 2026-08-13

- Version alignment with the 2.8.0 platform release. No functional changes; `environment` already defaulted to `production`, and sandbox API keys (`winr_test_…`) are the supported way to test.

## 2.7.0 — 2026-08-11

2.7.0 — 'Verify your email' soft-verification: a persistent chip on the streak
dashboard lets users confirm a newly-typed email (reusing the code screen);
never blocks daily play, only prize-draw eligibility.

## 2.6.3 — 2026-08-11

2.6.3 — firstName/lastName are now optional on WINRUser; pass only the identity
data you have and the SDK captures the rest (email via the capture screen).

## 2.6.2 — 2026-08-11

Age-gate text honors publisher config; push notifications functional on
Android/web; resend keeps the code screen; error screens pick up publisher
branding.

- **Age-gate compliance**: the capture screen's age checkbox no longer
  hardcodes "18". The SDK now parses the server's `ageGateEnabled`,
  `ageGateMinAge`, and `ageGateText` (nested `copy.emailCapture.ageGateText`,
  then flat `copy.ageGateText`) and renders the publisher's `ageGateText`
  verbatim when present; otherwise it BUILDS "I confirm I am {minAge} years of
  age or older" from `ageGateMinAge` (default 18) — never a hardcoded 18.
- **Resend keeps the code screen up**: requesting a fresh adoption code no
  longer flips back to email capture first, so a failed resend can't strand
  the user there. The code-entry screen stays up throughout; failures surface
  in the inline code-error slot ("Couldn't send a new code…") and the original
  consents are reused.
- **Adoption-code error taxonomy**: code-check failures now map three ways
  from the backend's reason — "expired" → "That code expired…", "attempts" →
  "Too many attempts…", otherwise → "That code didn't match…" — instead of
  collapsing everything to "didn't match".
- **Error-screen branding**: the empty/no-giveaway and geo-blocked screens'
  CLOSE button now uses the publisher accent color instead of WINR blue,
  matching the dashboard and session-expired screens.
- **SDK version string**: `sdkVersion` is now sent as "2.6.2" without a
  leading `v`, matching the iOS/Android/web SDKs (both the constant and the
  request-defaults fallback).

## 2.6.1 — 2026-08-11

In-experience privacy opt-out (delete my data); District of Columbia added to
the prize-claim form.

- **Privacy choices** — the how-it-works ("?") screen gains a muted "Privacy
  choices" link. It raises a destructive confirmation ("Delete my data & stop
  participating"); confirming performs the existing RTD opt-out
  (`WINR.optOut()`), shows "Your data has been deleted.", and dismisses the
  experience. Failure keeps the confirmation up with "Something went wrong.
  Please check your connection and try again." — never a pretended success.
- **District of Columbia** in the prize-claim state dropdown, per the official
  rules' "50 states and the District of Columbia".

## 2.6.0 — 2026-08-10

User-facing error messaging per the Master Field List; honest failure states
— no fabricated claim success.

- **Centralized copy** (`WINRV2Strings`): every user-facing error/notice
  string lives in one file, matching the Master Field List's "User Message
  (UI)" column exactly. Raw backend error text is never rendered.
- **Email capture**: inline "Please enter a valid email address." under the
  field (after it's touched or a submit is attempted). A failed submit now
  keeps the user on capture with "Something went wrong sending your email.
  Please try again." — and the email-confirmed flag is persisted only AFTER
  the backend accepts the submit (previously a failed submit looked complete
  forever).
- **Winner claim form**: first/last name validated (unicode letters, spaces,
  apostrophes, hyphens, periods, max 50) with inline errors; the optional
  phone must normalize to 10 US digits (leading 1 allowed) or CONTINUE is
  blocked with "Please enter a valid 10-digit mobile number."
- **Duplicate same-day entry**: a claim rejected as already-claimed (e.g.
  entered on another device) shows a transient dashboard notice instead of
  silence.
- **Failed auto-claim**: the dashboard shows the honest unclaimed state plus
  "We couldn't record today's entry. Check your connection and try again."
  with a TRY AGAIN affordance — never a fabricated local success.
- **Geo-blocked**: dedicated "Not available in your location" state (US-only
  messaging) instead of the generic empty state.
- **Session expired**: when token refresh AND re-registration fail, a
  dedicated "Your session has expired. Please try again." state with a RETRY
  button that re-registers the device and reloads.

## 2.5.3 — 2026-08-10

Auto-open now survives host boot navigation.

- **Fixed the drawer being destroyed by splash-screen navigation.** Apps that
  boot through a splash and navigate with stack-clearing calls (`Get.offAll`,
  `pushAndRemoveUntil`) destroyed the auto-opened drawer moments after it
  appeared — and the SDK had already burned its once-a-day flag, so it never
  returned that day. The SDK now detects that the route was removed without
  user interaction, refunds the daily flag and unregistered-impression count,
  and retries (up to twice) after the navigation settles.
- **New `WINR.holdAutoOpen()` / `WINR.releaseAutoOpen()`.** Hosts with a boot
  flow can hold the once-a-day auto-open during startup and release it once
  their main screen is mounted, so the drawer always presents over the right
  screen.

## 2.5.2 — 2026-08-10

Presentation polish — fixes a visibly broken dismiss animation.

- **Fixed ghosted cross-fade on dismiss.** The experience route applied its own
  200ms whole-screen fade on top of the widget's 450ms slide-down, and popped
  280ms in — mid-dismiss, the still-visible sheet double-exposed over the host
  app. The route now has no transition of its own; the widget's scrim fade and
  sheet slide run to completion before the pop.
- **Publisher logo no longer pops in.** On a cold open (e.g. auto-open at app
  launch) the header logo could appear a few frames after the drawer. It now
  eases in over 200ms when it wasn't already cached.

## 2.5.1 — 2026-08-10

Consent correctness and cross-device security.

- **Marketing consent checkbox starts UNCHECKED** — consent is an affirmative
  act (pre-ticked boxes are invalid under GDPR and disfavored by US state
  regulators). Declining still blocks nothing.
- **Email pre-fill**: pass your signed-in user's email via `WINRUser.email` and
  the capture screen shows it read-only — the address the user consents for is
  always one they proved to you. Malformed values fall back to the editable
  field.
- **Guest sessions**: no account system, or the user is signed out? Use the
  guest sentinel (or omit the user on web). The SDK mints a stable per-install
  `winr_guest_…` id for attribution; re-configure with the real user later and
  the streak carries over.
- **Verified adoption**: typing an email that already belongs to an existing
  WINR account now requires a 6-digit code sent to that inbox before the
  streak transfers to the new device. Fresh signups and pre-filled partner
  emails never see it.

## [2.5.0] - 2026-08-06

### Breaking

`WINR.deleteUserData()` is **removed**. Use `WINR.optOut()`. The old call
hard-deleted entry records — the evidence a drawing was fair — left no
tombstone so delete-and-re-register farmed entries, and never cleaned
prize-claim PII. `optOut()` is identity-wide and complete.

### Fixed

The example app shipped a placeholder API key and so could never run as
provided.

## [2.4.0] - 2026-08-05

Consent capture, matched across all four WINR SDKs.

### Added
- **Marketing-consent checkbox on the capture screen.** A second checkbox sits
  directly below the 18+ age gate, styled identically to it, reading "I agree
  to receive marketing emails from {PublisherName}" — the backend interpolates
  the publisher's name and sends the finished string as
  `sdkConfig.copy.emailCapture.emailConsentText` (the flat legacy
  `sdkConfig.copy.emailConsentText` is honored as a fallback); with no config
  the SDK falls back to "I agree to receive marketing emails from this app".

  The box governs **marketing email only**. It is **pre-checked**, and
  declining it affects **nothing else**: the CTA stays enabled, the entry is
  submitted normally, and WINR still contacts the user if they win — winner
  contact is operational and no checkbox gates it. The age gate is unchanged —
  still unchecked by default, still the thing that (with a valid email)
  enables the CTA.

### Changed
- **Age confirmation is now transmitted and stored server-side.** `submitEmail`
  previously sent only `{ email, marketingConsent }` with a hardcoded consent
  value; it now sends `{ email, ageConfirmed, marketingConsent }` carrying the
  real state of both checkboxes. `ageConfirmed` is always present — the
  backend keys off it to tell a 2.4.0+ client from a legacy one.
- `WINRV2CaptureView.onSubmit` now takes `(String email, {required bool
  ageConfirmed, required bool marketingConsent})` instead of a bare email
  string. Internal API — publisher integrations are unaffected.

## [2.3.3] - 2026-08-05

Three defects found testing the SDK inside a real publisher app.

### Fixed
- **Prize headline no longer overlaps itself.** The prize card's cash lockup
  ("WIN $1,000" over "CASH PRIZE") set `height: 1.0` on the big line — a line
  box exactly `fontSize` tall with NO leading — and then pulled the second
  line up into it with `Transform.translate(offset: Offset(0, -5))`. Inter
  Black's real metrics don't fit a 1.0 line box, so the two lines physically
  collided; the iOS original is safe only because SwiftUI's `VStack(spacing:
  -5)` operates on line boxes that carry natural leading. Both display lines
  now carry real leading (1.15) with no negative offset, and the whole lockup
  shares ONE `FittedBox` so a narrow screen scales both lines by the same
  factor. Same leading fix applied to the wrapping non-cash lockup ("Win a
  $500 Amazon Gift Card").
- **The drawer no longer sits on a spinner for seconds.** It auto-opens ahead
  of its sequential network calls (registerDevice → getActiveGiveaway →
  claim). When the device already has a cached giveaway and streak, the real
  dashboard now paints IMMEDIATELY from that cache and the fresh response
  reconciles silently in place — the same no-replay reconcile the celebration
  staging already used (a celebration staged after the cache render still
  fires exactly once). The email-capture gate is unchanged: an unconsented
  user never sees a cached dashboard.
- **Cold start shows a skeleton, not a bare spinner.** With nothing cached to
  paint, the loading view is now a pulsing block-out of the real layout
  (header, prize card, three streak tiles, come-back bar, pill) in the
  drawer's own colors instead of a centered `CircularProgressIndicator` and
  "Loading…".
- **The prize image arrives with the card instead of popping in after it.**
  The publisher's `prizeImageUrl` (and logo) are now decoded into the image
  cache as soon as the SDK learns the giveaway config — at registration and
  on every refresh, mirroring the iOS GIF prewarm — so the card normally
  paints its art on its first frame. A cold URL fades in over ~200ms against
  the card's dark background rather than flashing, and a broken one falls
  back to the bundled cash hero.
- **A successful email submit now marks the cached email-consent flag
  immediately.** `WINR._cachedEmailConsent` was only ever refreshed by
  `getActiveGiveaway`, so between capture and the next refresh the SDK still
  believed a just-registered user was unregistered. Not reachable today — the
  once-a-day auto-present mark is checked before the unregistered impression
  cap — but the correctness no longer depends on the order of two unrelated
  guards.

## [2.3.0] - 2026-08-04

### Added
- **Winner prize-claim flow (Joe's stepped Figma design)** — when the
  backend marks the user as the drawn winner (`prizeClaim.status ==
  "pending"` on `getActiveGiveaway`), the drawer opens on the winner splash
  instead of the dashboard: CONGRATULATIONS! + prize strip → the stepped
  form over the gold-sparkle backdrop — STEP 1 OF 3 "TELL US ABOUT
  YOURSELF" (names, the LOCKED masked winning email from
  `prizeClaim.maskedEmail` with a generic fallback, optional phone) →
  STEP 2 "WHERE SHOULD WE SEND YOUR PRIZE?" (US address, 50-state dropdown,
  Country locked to United States) → STEP 3 "PLEASE SHARE A LITTLE"
  (optional story + social glyph row; pure-Dart has no share sheet, so the
  glyphs copy the winner line to the clipboard) → review "ALMOST DONE!"
  with the three consent checkboxes PRE-CHECKED (defaults true per the Aug
  2026 CTO decision; unticking any disables SUBMIT) → `submitPrizeClaim`
  (now including `story`) → confirmation with the gold OFFICIAL WINNER card
  (trophy breaking the top border, serif name, "MONTH, YYYY • claimNumber")
  and RETURN TO APP. Progress dots + "STEP N OF 3", back chevron from step
  2, one-direction horizontal slide between steps. NOTE: iOS/Android/web
  run this as 4 steps; Flutter deliberately SKIPS the photo step (this
  package ships no image-picker dependency — pure-Dart) and renumbers to 3,
  rather than showing a step whose only actions are disabled.
  `photoBase64` stays wired in the API for future use. Appears
  automatically; no integration work. The daily auto-claim still fires
  silently while the flow is up, and an already-submitted claim shows the
  normal dashboard.

### Changed
- **First-frame celebration beat, Day 1 AND Day 2+ (unified)** — on a
  claim-day open the dashboard mounts with a grant already staged, so the
  celebration is the first visible frame. Day 2+ stages a PREDICTED grant
  from the pre-claim status (the SDK's ladder math mirrors the backend)
  while the real claim runs in the background and reconciles totals/streak
  silently in place (no second celebration; failures settle back to server
  truth quietly). Day 1's "You're in!" welcome modal is GONE (CTO decision):
  after email submit the claim is awaited while the capture spinner is
  still up, and the dashboard mounts celebrating from the REAL grant —
  count-up 0 → N with burst, Day-1 tile explosion + check + falling
  confetti, toast-first bar headlined "YOU'RE IN!" (Day 2+ keeps "YOU'RE ON
  A ROLL!"; the subline is unchanged), GOT IT closes. The 2.2.0 "CLAIM N
  ENTRIES" tap is gone — nothing to press, the pill reads GOT IT
  throughout.
- **Toast-first come-back bar, new copy** — on celebration opens the bar's
  first visible state is the "YOU'RE ON A ROLL! / Your {N} entries have been
  added automatically." toast; it holds ~2.5s, then slides once to the
  resting come-back pitch. Non-celebration opens rest on the pitch.
- **Reveal-beat tile: confetti-burst explosion + restored check/confetti** —
  the active day tile keeps the breathing glow, drifting confetti field, and
  the small animated check drawing into the icon slot, now topped by a
  one-shot confetti-burst overlay that explodes over the tile (the big-check
  tile-burst asset was rejected and removed). The burst fires only on a
  ready→active flip, never on a same-day reopen.
- **Count-up total with burst** — Total Entries counts up (ease-out) and pops
  a confetti burst as it lands.
- **Prize card — the Delta A/B visuals** — dark and full-bleed: the prize
  image fills the whole card, the streak/total-entries stats sit in a solid
  black strip inside the top edge, and the headline overlays the bottom over
  a black→transparent scrim, in two layouts (A: right-aligned "WIN $1,000 /
  CASH PRIZE" for cash; B: centered "Win a {Prize}" + accent value line
  otherwise).

## [2.2.0] - 2026-08-04

- Day 2+ reveal flow (mirrors iOS): the auto-claim still fires silently the
  moment the drawer opens, but returning users no longer get the celebration
  modal. The dashboard holds YESTERDAY's numbers — streak label N-1, pre-claim
  total, today's tile in a new `ready` state (breathing glow + white flame, no
  checkmark, no confetti) — behind a "CLAIM N ENTRIES" pill. Tapping it is the
  reveal: the tile flips to active (draw-on check + confetti), the streak label
  advances, the total counts up to the post-claim value, and the pill becomes
  "GOT IT" (which closes the drawer).
- Day 1 keeps the "You're in!" celebration modal as its reveal, but its GOT IT
  now dismisses the whole experience (previously settled on the dashboard).
- Email-capture CTA renamed "GET MY N ENTRIES" → "CLAIM MY N ENTRIES".
- "Already claimed" cross-device fallback and silent auto-claim failure are
  unchanged (plain dashboard, no reveal).

## [2.1.0] - 2026-08-04

- Removed (BREAKING): manual `WINR.present()` — the experience is exclusively
  auto-opened by the SDK (at most once per calendar day, respecting the server
  kill switch, the unregistered impression cap, and RTD opt-out). Attach
  `WINR.navigatorKey` to your `MaterialApp`; there is no manual launch API.
- README corrections (installation via pub.dev, auto-open-only integration)

## 2.0.0 (2026-08-03)

- V2 experience — full port of the iOS V2 design (WINR-High-V2 Figma):
  - Bottom drawer over the host app (dim backdrop, gunmetal sheet flush to
    bottom/sides, top corners rounded 30, ~90% height, spring slide-up)
  - Email capture ("VISIT. EARN. WIN."), prize-derived white strip, 18+ gate
  - Dashboard: prize card with cash lockup / prize headline, horizontally
    scrolling streak rail (106x134 tiles, active tile glow + confetti +
    draw-on check, "+N EVERY DAY!" accelerator tiles), come-back bar,
    optional "WE HAVE A WINNER!" banner + winner modal
  - Celebration modal (Day-1 "You're in!" vs Day-2+ streak variants,
    looping confetti, animated checkmark; explicit dismiss only)
  - How-it-works with back arrow in header and visit-mode copy variants
- Bundled Inter (400–900) + Oswald (500/700) fonts and Figma image assets
- Auto-open: presents itself on the first app-open of each calendar day
  (attach `WINR.navigatorKey`); respects the server kill switch
  (`sdkConfig.experience.autoOpenEnabled`), the unregistered impression cap
  (default 3), and RTD opt-out
- Auto-claim on open — a successful claim always lands on the celebration;
  "Already claimed" is silent with a one-shot re-load to sync totals
- Ladder math mirrors the backend exactly (milestone accelerators beyond the
  explicit ladder)
- API models: `prizeImageUrl`, `streakMode` (visit mode), `latestWinner`,
  `sdkConfig.experience` flags, richer claim response; new `WINR.optOut()`
- BREAKING: removed the rewarded-video/bonus flow (provider interface,
  `WINROptions.rewardedVideoProvider`, claimBonusEntries), `presentAsCard`,
  and the V1 server-driven copy/media theming; `WINR.present` now returns
  `Future<DailyEntryGrant?>`

## 1.0.0

- Initial release
- Daily streak engagement system (3-tier: base, weekly bonus, monthly bonus)
- Email capture with age gate (13+)
- Rewarded video provider interface (AdMob, AppLovin, IronSource, Unity)
- Push notification support via FCM
- Server-driven SDK config (copy, branding, theme)
- GDPR compliance (deleteUserData)
- Offline resilience (cache claims locally)
- Certificate pinning for Cloud Functions
- Customizable Material 3 UI with dark theme
- Full analytics adapter system
- Geo-fencing support
