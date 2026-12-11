/// Last uncaught error captured at runtime (in-memory only, never leaves
/// the device).
///
/// Why this exists (2026-12-11, Vgotel Note 23, Android 14): the user
/// installed the OLD 189 MB Phase 1 APK and got a native "Afzal E Services
/// Shop has stopped" dialog before any UI appeared — a crash that happens
/// before Dart code runs leaves nothing on screen to report. The Phase 3
/// build opens to Login, but if any build still stops on launch, this
/// record (shown in Settings → Diagnostics) plus the steps there tell the
/// shop exactly what to send back: the dialog text, whether the logo/Login
/// ever appeared, and App info → Storage / version.
///
/// This only captures errors that reach Dart (FlutterError / async zones).
/// A native crash before the engine starts (bad APK, wrong ABI, a native
/// library failing to load) cannot be captured in-app — for that, the
/// Diagnostics screen tells the user how to read App info instead.
library;

class CrashLog {
  static String? lastError;
  static DateTime? lastErrorAt;

  static void record(Object error, [StackTrace? stack]) {
    lastError = '$error';
    lastErrorAt = DateTime.now();
  }

  static void clear() {
    lastError = null;
    lastErrorAt = null;
  }
}
