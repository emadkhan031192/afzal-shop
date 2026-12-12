import 'package:flutter/material.dart';

/// Bare isolation test — Afzal E Services Shop crash investigation.
///
/// This is the absolute minimum Flutter app: NO plugins, NO Firebase,
/// NO camera, NO network, NO assets. It exists to answer one question:
/// can this phone (Vgotel Note 23, Android 14) run a Flutter app with
/// package com.afzaleservices.shop at all?
///
/// ROOT CAUSE FOUND 2026-12-12: every APK shipped so far declares the
/// launcher activity `com.afzaleservices.shop.MainActivity` in the
/// manifest, but the repo never contained a MainActivity source file
/// (never tracked in git), so no built APK contains that class — only
/// the generated R classes exist under com.afzaleservices.shop.
/// Android therefore throws ClassNotFoundException the moment the app
/// is launched, before a single line of Dart runs. That is why every
/// APK — Phase 1 to Phase 4 and the no-scanner test — showed
/// "Afzal E Services Shop has stopped" before any UI, and why no
/// Firebase/scanner fix could ever help. This test branch restores the
/// standard Flutter MainActivity, so if this build opens, the missing
/// MainActivity is proven to be the whole crash.
void main() {
  runApp(const BareTestApp());
}

class BareTestApp extends StatelessWidget {
  const BareTestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Afzal Shop Test',
      home: Scaffold(
        appBar: AppBar(title: const Text('Afzal Shop Test')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Afzal Shop Test — Hello',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 16),
                Text(
                  'BARE HELLO v1.1.0-test2',
                  style: TextStyle(fontSize: 18, color: Colors.deepOrange),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 16),
                Text(
                  'If you can read this, the phone runs Flutter.\n'
                  'The crash was the missing MainActivity.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
