# App v1.1.0+10 — Port of web v16.1b–e + Price Check

Repo: `emadkhan031192/afzal-shop` (branch `main`, package `com.afzaleservices.shop`)
Version: **1.1.0+10** (pubspec). Login label stays `v1.1.0`.

## Commits

| Commit | What |
| --- | --- |
| `88c8b4b` | Port v16.1b–e + Price Check (v1.1.0+10) |
| `96d5767` | Fix duplicate `onPaid`/`onPaidUsed` in `createInvoice` (CI analyze) |
| `6e8667c` | Fix CI failures: PKT time padding/double-shift, cash-floor message, print-delete sale row, old-test cash seeding |
| `1c15a4b` | Keep LoadPage Sell Load heading above the fold (CI: 4 title tests) |

## CI — GREEN

- Run: **49092831602** — https://github.com/emadkhan031192/afzal-shop/actions/runs/49092831602
- Status: SUCCESS (9m59s). `dart format --output=none --set-exit-if-changed` clean,
  `flutter analyze --no-fatal-infos`: **0 errors, 0 warnings, 34 infos**
  (all `use_build_context_synchronously`, pre-existing pattern).
- Tests: **259 passed, 0 failed** (was 213 at v1.1.0+9; +46 new: 40 in
  `port_v16c10_test.dart`, 6 in `price_check_test.dart`).
- CI took 4 runs to green: analyze error (duplicate locals), 23 test
  failures (cash floor vs old tests + PKT time bugs + print-delete row),
  4 LoadPage title failures (chips pushed the heading below the fold).

## APK sizes (run 49092831602)

| Artifact | Compressed (GitHub) | Actual APK |
| --- | --- | --- |
| Release arm64 (`app-arm64-v8a-release.apk`) | **14,777,401 B (14.09 MB)** | **28,910,191 B (27.57 MB)** |
| Debug arm64 | 68,094,854 B (64.94 MB) | — (not downloaded) |
| Universal debug | 100,641,507 B (95.98 MB) | — (not downloaded) |

- Release arm64: https://github.com/emadkhan031192/afzal-shop/actions/runs/49092831602/artifacts/16667327811
- Debug arm64: https://github.com/emadkhan031192/afzal-shop/actions/runs/49092831602/artifacts/16667905164
- Universal debug: https://github.com/emadkhan031192/afzal-shop/actions/runs/49092831602/artifacts/16667537030

## Per-part checklist

### v16.1b DELETE FIX — built
- Delete reverses money + stock by record id, incl. Quick Sale sales with
  NO invoice (direct `SL-<saleId>` ref/recordId link); self-heal prunes
  orphan money rows by direct link; delete survives reload/re-sync.
- Sales (Invoices) page: month boxes labelled `This month (1–13 Dec)`
  (dynamic `Ui.monthRangeLabel()`), "Show this month's sales" toggle,
  every month-view row clickable → date jumps to that sale's day.
- Tests assert: delete Rs 100 print + Rs 350 product → Total 11,300 →
  10,850, Cash 9,300 → 8,850, stock restored.

### v16.1c PAKISTAN DATE — built
- "Today" from Asia/Karachi explicitly: `DateTime.now().toUtc() +
  Duration(hours: 5)` (`Ui.nowPk()` / `pkDateKeyOf()`), never UTC,
  never device zone. No timezone package.
- Applied to ALL record dates, picker defaults, "Showing:" labels, month
  keys, Cash Close day, invoice numbers, To-Do tomorrow, monthly expense
  months, Reports presets, Dashboard 7-day chart, receipt dates.
- Old records keep saved dates (no re-dating). Tests: 02:00 PKT 13 Dec →
  2026-12-13; 22:00 PKT 12 Dec → 2026-12-12; month/year boundaries.

### v16.1d TIME DISPLAY — built
- PKT time with the date: top date pill (`13 Dec 2026 · 12:03 AM`),
  Dashboard "Showing:" label (today only), Sales DATE column (each sale's
  saved time; no saved time → date only, never invented), invoice
  Professional/Text/Thermal receipt date + current PKT time. 12-hour
  AM/PM, 2-digit hour (`02:30 PM`, like the web's Intl 2-digit hour).
- Bugs fixed during CI: `pkDateTimeLabel` double-shifted (+5h twice);
  hour was not zero-padded.

### v16.1e fix 2 — Udhar online Send — built
- Udhar Send posts NO cash leg (Cash +0; Balance Due +amount+fee; delete
  reverses all). Creating an Udhar invoice adds the transfer owed to the
  customer's Balance Due (`onlineUdharExtra`, stored on the invoice so
  delete reverses it); create+delete cycle never drives Balance Due
  negative (tested twice in a row).

### v16.1e fix 3 — Restore pushes to Firestore — built
- `restoreJson` returns `Future<bool>` (true only after the push lands);
  respects tombstones (never resurrects deleted/cleared ids); offline
  restores are flagged `restorePending` and re-pushed before the next
  load (`retrySync` pushes before `_loadFromFirestore`).
- LIMITATION: an offline restore survives only while the app stays open
  — there is no local persistence layer beyond the Firestore cache, so
  rows restored while offline are lost on restart. In-session case is
  protected.

### v16.1e fix 4 — ONE fee store — built
- `etRates` is the only store read (Online page form, Quick Sale,
  invoice lines). Defaults Send Rs 10 / Withdraw Rs 20 per Rs 1000,
  editable via `setEtRates`. Legacy `money['onlineRates']` migrates once
  (non-default legacy wins over still-default `etRates`) and is then
  kept only as a mirror for old builds; nothing reads it.

### v16.1e fix 5 — Cash floor — built
- `_requireCash` refuses Cash below zero on Buy Load, cash expenses,
  Send/Withdraw cash legs, invoice cash payments, monthly Mark Paid
  (via `addExpensePocket`). Message: `Not enough in Cash — you have
  Rs X, you tried Rs Y.` (rs-formatted, e.g. `Rs 1,000`).
- Old tests that seeded via Buy Load / deposit / Mark Paid with Cash 0
  were updated to seed cash first (fix 5 refuses by design).

### v16.1e fix 6 — Double-save guard + invoice numbers — built
- Idempotency key on `createInvoice` / `createSale` (repeat key returns
  the first number/id); invoice numbers from max-used+1 (tested 001,
  002, then hand-stamped `INV-<today>-007` forces next to 008).
- UI: per-form save key regenerated after each success + Save buttons
  disabled while a save is in flight (InvoicePage, Quick Service /
  Product / Print, SellScreen).

### v16.1e fix 7 — Delete-path gaps — built
- Invoice delete removes SL- ledger rows for linked sales; print-delete
  drops the invoice line AND its invoice-born sales row AND the Pending
  order/to-do (bill shrinks; Cash/moneyTxns/sales all empty in test);
  recharge backfill from invoice pocket/paid share, matching cat
  `recharge` OR `load`, exact-ref first.

### v16.1e fix 8 — Clear All safety — built
- `clearAllShopData()` returns `Future<bool>`; when online it attempts
  the batched server wipe first and returns false with local data
  untouched on failure; tombstones survive sync.
- UI (Settings): Clear button disabled until a backup was exported in
  this session OR "wipe WITHOUT a backup" is ticked; Firebase password
  re-auth (`EmailAuthProvider.credential`, password typed, never stored)
  while signed in; success reported only when the wipe lands. Offline
  (no signed-in user) the local wipe goes ahead after gate + confirm.

### v16.1e fix 9 — Revenue vs Turnover split — built
- Revenue = real sales only (ledger kinds `sale`/`print`/`service`);
  Turnover = Load + Online + Cash In moved (`load_buy`, `load_sell`,
  `online_send`, `online_withdraw`, `online_deposit`, `cash_in`).
  Buy Load 5000/5120 → Revenue +0, Turnover +5,000, Earned +120,
  Cash 4,800, Load 7,120, Total 11,920 (tested).
- Reports page now shows Revenue (real sales) + Turnover (money moved)
  separately (`revenueInRange` / `turnoverInRange`).

### v16.1e fix 10 — Counter speed + save speed — built
- Dashboard Quick Print presets: Photocopy ×1/×5/×10, Colour ×1/×5,
  Passport ×1 (live Services-List prices; zero price → "set the price
  on the Printing tab first").
- Rs 100/200/500/1000 amount chips on the 5 main money forms: Online
  Accounts page, Quick Sale Transactions, Quick Sale Load, Sell Load
  (LoadPage), Expense (via `Ui.moneyPrompt`, which now carries the
  chips). LoadPage Buy Load has NO chips on purpose — they pushed the
  Sell Load heading below the fold (see below).
- Pay Udhar: "Full (Rs X)" chip in the amount prompt (full amount was
  already pre-filled). Close Day button on Dashboard. Quick Sale
  Products scan-Enter (exact code / single hit → select + save at once,
  qty 1, Cash). Stock code search (name/brand/code; Enter narrows to
  the exact code).
- Save speed: one `WriteBatch` per collection push (`_pushCollectionBatch`,
  `_deleteCollectionBatch`, 450 ops per chunk).

### Cash In delete in Sales history — VERIFIED, not rebuilt
- Tests only (Cash pocket, online pocket, old entry 11 Dec): full
  reversal, stays gone after reload/heal. Existing path confirmed.

### PRICE CHECK — built (new feature)
- Home/Dashboard button `📷 Price Check — scan to see selling price`
  under the + New Sale / Print / Load / Send buttons, after login only
  (NOT on Login — tested).
- `PriceCheckPage`: camera scanner reusing the existing `ScanPage`
  (`mobile_scanner`) + manual code/name input. Shows ONLY name +
  selling price (big, clear). No buy price, no stock qty, no totals,
  no money, no edit/delete, no navigation elsewhere. Back returns to
  Home. Unknown code → `Not found — check the code` and nothing else.
- Reads the local store only (offline; empty store → not found, never
  crashes). No extra permission beyond the camera the scanner already
  uses. Widget tests: selling-price-only, unknown code, empty store,
  Back to Home, button present on Home, absent on Login.

### KEEP WORKING — verified by the green suite
- Firebase Android live sign-in + sync, Dashboard B+C + Current/
  With-expenses toggle, Transactions guard, delete everywhere + ledger
  recompute + self-heal, monthly shop expenses, Add Cash, fonts, hide
  number/Sign Out, StoreScope (Price Check pushed via `pushStorePage`
  with the store; covered by its widget tests), QR, Thank You cards,
  Services To-Do, Cash Close, duplicate-sale guard, date pickers,
  v1.1.0 label on Login, invoice formats Classic/Minimal/Professional
  (default)/Text/Thermal + Thermal PDF. Bluetooth Thermal Print NOT
  wired — the no-printer dialog offering Thermal PDF is kept.

## Cut / not built (explicit)

- **Withdraw-on-Udhar semantics** — open question on the web, unchanged
  (do not guess).
- **Per-account fee rates** — web fix 4 uses one global pair; unchanged.
- **Delete driving Cash negative** — open question; the cash floor does
  not block deletes.
- **Cash In / bonus as Profit** — unchanged (open question).
- **LoadPage Buy Load amount chips** — deliberately left out: the chips
  pushed the Sell Load heading below the fold and broke 4 title tests;
  the 5 spec'd chip forms are covered elsewhere. The Sell Load chips
  on the same page stay.
- **Web fix 7 R5 (`setCashOpen` base-only)** — not ported: the app's
  `setCashBalance(desiredCurrent)` already does base = desired − ledger
  sum, the equivalent behaviour.
- **Web fix 10b as `DB.beginBatch`/`DB.endBatch`** — implemented as one
  `WriteBatch` per collection push instead (same effect).

## Still UNTESTED on a live device

- Everything in this build: install on the user's phone, sign in,
  Price Check scan, delete Quick Sale product, midnight-PKT sale dating,
  Udhar Send 5,000, Buy Load refusal, Clear All gate + re-auth,
  Restore while offline, Close Day.
- The local `flutter test` run on this VM hung in the test compiler
  (frontend_server idle at ~1% CPU); verification is via CI only.
- The standalone Dart SDK used for `dart format` was removed after use
  (see below).

## Notes for the user test (numbered)

1. Install release arm64 from the link above → Login shows **v1.1.0**.
2. Sign in (live Firebase) — or Continue Offline.
3. Home → **Price Check** → scan a product QR → only name + selling
   price shows.
4. Quick Sale → Products → sell one → Sales → delete it → money +
   stock reverse (Cash/Total drop by the sale, stock qty back).
5. Make a sale at/after midnight PKT (00:00–00:59) → dated the new day;
   a 22:00 PKT sale stays the old day.
6. Invoice → Online line → Easypaisa Send **5,000**, pocket **Udhar** →
   Cash +0, Balance Due +5,050; delete the invoice → everything back.
7. Load → Buy Load **5,000** with Cash under 5,000 → refused with
   "Not enough in Cash — you have Rs X, you tried Rs 5,000."

## Cleanup

- Standalone Dart SDK (`/tmp/dart-sdk`, `~/dart-sdk.zip`) removed after
  use; `/tmp/apk-v10` and the local `build/` from the hung test run
  removed. Pre-existing dirty files (`macos/…GeneratedPluginRegistrant.swift`,
  `pubspec.lock`, `windows/flutter/generated_*`, `build-check-v17/`) were
  left untouched and uncommitted.
- `.gitignore` still excludes `android/app/google-services.json`
  (verified); it was never committed. No web HTML was uploaded anywhere.
