# Firebase Android — real google-services.json wired in (v1.1.0+7)

Date: 2026-12-12. App version 1.1.0+7 (commit to follow).

## What was wired

The Android app `com.afzaleservices.shop` is registered in the Firebase
Console under project `afzal-shop-a49ad`. Its `google-services.json`
was verified (non-secret fields only): project id `afzal-shop-a49ad`,
package name `com.afzaleservices.shop`, one Android client entry.

## Where the file lives — NOT in the repo

The repo is public, so `google-services.json` is **never committed**:

- GitHub Actions secret **`GOOGLE_SERVICES_JSON`** (base64 of the file)
  on repo `emadkhan031192/afzal-shop`. Verified set (name only, never
  the value).
- CI step in `.github/workflows/build-apk.yml` ("Write
  google-services.json from secret") decodes it to
  `android/app/google-services.json` right after checkout, before any
  build step. A follow-up step verifies only the non-secret fields
  (project id + package name) and fails the run on mismatch.
- `android/app/google-services.json` is in `.gitignore` (verified with
  `git check-ignore`).
- The file itself, its api key, client id and any other credential value
  appear nowhere in the repo, logs, or this note.

## What changed in code

- `android/settings.gradle.kts`: google-services Gradle plugin
  (`com.google.gms.google-services` 4.4.2) declared with `apply false`.
- `android/app/build.gradle.kts`: plugin applied **only when**
  `google-services.json` exists, so a local debug build without the file
  still compiles (falls back to web options / offline).
- `lib/core/firebase_ready.dart`: `ensureInitialized()` now tries the
  **native Android config first** (`Firebase.initializeApp()` with no
  options — reads the Android appId the google-services plugin generated
  from the file), then the web `firebaseOptions` fallback, then offline.
  New pure helper `resolveInitPlan()` returns `[native, webOptions]`
  so the order is unit-tested. No login-screen design change, no offline
  queue / sync-collection / money-logic change.
- `test/firebase_ready_test.dart`: init-plan order test + sign-in
  enabled exactly when Firebase is ready.
- `pubspec.yaml`: version bumped 1.1.0+6 → 1.1.0+7.

## What this means for sign-in

- **With the file in the build (all CI builds):** Firebase initialises
  with the real Android app, sign-in is ENABLED (email/password), and
  the app syncs live with the web system (structured Firestore
  collections, offline queue, stock by increment, one-time migration
  from `aes5_*` blobs — unchanged).
- **Without the file (local debug build):** the old guard stays —
  sign-in disabled, "Continue Offline" works, nothing crashes.

## Still untested on a live device

- Live sign-in with the user's real account on his Vgotel Note 23.
- Live app ↔ web sync after sign-in.
- Live profit/history check on his real data.
