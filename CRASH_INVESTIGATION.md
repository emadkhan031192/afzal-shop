# Crash investigation — "Afzal E Services Shop has stopped" (2026-12-11)

## ⚠️ ROOT CAUSE FOUND 2026-12-12 — missing MainActivity (read this first)

Every APK shipped so far declares the launcher activity
`com.afzaleservices.shop.MainActivity` in `AndroidManifest.xml`,
but **the repository never contained a `MainActivity` source file**
(`git log --all -- "*MainActivity*"` is empty — it was never tracked).
Verified on the real built artifacts, not guessed:

- Downloaded the Phase 4 CI arm64 **debug** APK (run 48853071210,
  106,811,537 bytes as downloaded) and ran `dexdump` over **all 18**
  dex files (debug builds have no R8 obfuscation). The only classes
  under `com.afzaleservices.shop` are the generated `R`, `R$drawable`,
  `R$mipmap`, `R$style` resource classes. **There is no
  `com.afzaleservices.shop.MainActivity` class in the APK.**
- The merged manifest in the same APK still declares the launcher
  activity as `com.afzaleservices.shop.MainActivity`
  (minSdk 24, targetSdk 36, compileSdk 36, versionName 1.1.0).
- The Phase 4 release APK (27,053,215 bytes as downloaded) is R8
  obfuscated, so class names alone cannot prove it there — but it was
  built from the same source, with the same missing file.

Consequence: Android tries to instantiate the launcher activity and
throws `ClassNotFoundException` the instant the app is tapped —
**before a single line of Dart runs**. That is exactly what the user
saw on every APK: "Afzal E Services Shop has stopped", no UI, no
logo, no Login. It also explains why nothing helped: the Phase 2/3
Firebase guards, the Phase 3 lazy init, removing `mobile_scanner`,
the release build — none of that code ever executed. The build
succeeds in CI because building does not require the activity class
to exist; only launching does.

Fix: add the standard Flutter launcher activity
`android/app/src/main/kotlin/com/afzaleservices/shop/MainActivity.kt`
(`class MainActivity : FlutterActivity()`). This branch
(`test/bare-hello`) includes it. Once this bare build opens on the
phone, the same one-file fix must be applied to `main` — nothing else
about the crash needs changing.

## What the user saw

WhatsApp self-chat screenshot, 11:44, Vgotel Note 23, Android 14:

- `app-debug.apk` **189 MB** (universal) — sent 4:58 PM and again 6:39 PM
- `app-arm64-v8a-debug.apk` **107 MB** — sent 11:29 PM
- System dialog: **"Afzal E Services Shop has stopped"** — App info / Close app.
  The dialog appears on launch, before any UI.

## What those files actually are (verified, not guessed)

| File the user has | Size | What it really is |
|---|---|---|
| `app-debug.apk` 189 MB | 189,306,532 bytes = 180.5 MiB | **The OLD Phase 1 local build.** `~/workspace/afzal-shop-app/build-apk/app-debug.apk`, dated 2026-12-11 11:02 — after the Phase 1 commit (10:52) and **before** the Phase 2 Firebase-guard fix (12:19) and Phase 3 lazy-init fix (14:08). It contains the original `main()` that awaited `Firebase.initializeApp` with a **web** appId before `runApp`, and an `AuthGate` that called `FirebaseAuth.instance.authStateChanges()` unconditionally. On Android that throws `core/no-app` at startup — a native "has stopped" before any UI. **This is the file the user installed. This is the crash.** |
| `app-arm64-v8a-debug.apk` 107 MB | ~107 MB | **Matches NO CI artifact.** Phase 2 arm64 = 67,593,665 bytes (64.5 MiB), Phase 3 arm64 = 67,724,647 bytes (64.6 MiB), Phase 2/3 universal = ~100.1–100.3 MB. A 107 MB arm64 file is not any build this repo produced — possibly a re-downloaded/re-zipped copy or a local build from another machine. **Do not install it; its contents cannot be verified.** |
| Phase 3 CI arm64 (correct file) | 67,724,647 bytes = **64.6 MiB / 67.7 MB** | Artifact `afzal-shop-android-apk-arm64-v8a-debug` from **CI run 48799190743** (commit `794419d`, Phase 3, green). Contains the lazy-Firebase fix: `runApp` first, Firebase in the background with a 10 s timeout, never touching FirebaseAuth/Firestore while not ready. |
| Phase 3 CI universal | 100,271,097 bytes = **95.6 MiB / 100.3 MB** | Artifact `afzal-shop-android-apk-debug`, same run 48799190743. Correct but bigger; arm64 is the one to install. |

## Exact instruction for the user

1. **Delete from the phone / WhatsApp — do NOT install:**
   - `app-debug.apk` **189 MB** (the Phase 1 build — the one that crashes).
   - `app-arm64-v8a-debug.apk` **107 MB** (unverifiable, matches no CI build).
   - Uninstall the currently installed "Afzal E Services Shop" app first
     (Settings → Apps → Afzal E Services Shop → Uninstall), then restart
     the phone.
2. **Install ONLY this file:**
   - `app-arm64-v8a-debug.apk`, **67,724,647 bytes (64.6 MiB / 67.7 MB)**,
     artifact `afzal-shop-android-apk-arm64-v8a-debug` from **CI run
     48799190743** (Phase 3 commit `794419d`). After the Phase 4 push, the
     equivalent file is the Phase 4 run's `afzal-shop-android-apk-arm64-v8a-release`
     (release build, even smaller) or its arm64 debug artifact — the
     coordinator will name the exact run number; the size check still
     applies (arm64 debug ≈ 65–68 MB, never 189 MB, never 107 MB).
3. **Expected result:** the app opens to **Login with the Afzal logo** and
   a **"Continue Offline"** button. Sign-in stays disabled until the
   Android app is registered in Firebase — offline is the reliable path.

## If the correct APK still shows "has stopped"

Do **not** claim the crash is fixed until the user confirms live. The
user must report back:

1. The exact dialog text ("has stopped" / "keeps stopping" / other).
2. Whether the Afzal logo or the Login screen **ever** appeared (even for
   a second), or the screen stayed black.
3. Settings → Apps → Afzal E Services Shop → App info: **version number**
   (Phase 4 shows **1.1.0**) and **Storage / app size**.
4. Which APK file was installed (exact name + size in MB) and whether the
   old app was uninstalled first.

## Deeper check — what else loads at startup

A native "has stopped" before any UI can also come from native/plugin
code that loads when the Flutter engine starts, before Dart `main()`
runs. Checked for Phase 4:

- **Plugins registered at engine start** (GeneratedPluginRegistrant):
  `firebase_core`, `cloud_firestore`, `firebase_auth`,
  `mobile_scanner` (CameraX + ML Kit barcode-scanning native libs —
  the heaviest native dependency), `share_plus`, `url_launcher`,
  `printing`/`pdf`. `qr_flutter` is pure Dart. None of these run Dart
  code before `runApp`, but their native libraries load at engine init.
- **Phase 1's crash is fully explained by Dart code** (Firebase init
  before `runApp` + unguarded `FirebaseAuth.instance`), so no plugin
  change was made in Phase 4. If the correct Phase 3/4 APK still stops
  before any UI, the next isolation step is a test build **without
  `mobile_scanner`** (the only plugin with large ML Kit native libs) to
  see whether the dialog disappears — that build is NOT made yet, only
  if the user reports the crash on the correct APK.
- **Debug vs release:** a debug APK is not by itself the cause (debug
  APKs run fine on Android 14), but Phase 4 CI now also builds a
  **release arm64 APK** (AOT, much smaller, no debug overhead) so the
  user installs a release build instead of a debug one.
- **In-app capture added in Phase 4:** `lib/core/crash_log.dart` —
  `FlutterError.onError` + `PlatformDispatcher.onError` record the last
  uncaught Dart error, shown in Settings → Diagnostics with the exact
  "what to send back" steps. A native crash before the engine starts
  cannot be captured in-app — that is why the App info steps above
  exist.
- The stale 189 MB file has been **deleted from this workspace**
  (`build-apk/` removed) so it cannot be sent to the user again.
