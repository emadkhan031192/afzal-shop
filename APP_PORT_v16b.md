# App Port — Web v16b (Phase 1) → Flutter (v1.1.0+8)

Port of all web v16b Phase 1 changes into the Flutter app, plus the five
app invoice formats. Web file NOT touched. No price, rate, or money rule
was changed. Old bills keep their saved totals.

## What was built (per part)

### 1. Printing price list on the Printing tab — BUILT
- New "🖨️ Printing price list" card at the top of the Printing page,
  grouped **Photo / Colour / Black & White / Other printing**, each
  service with its price from the single Services List.
- Tap a price to edit it in place (money prompt). The edit calls
  `ShopStore.updateServicePrice` — one price list underneath, shown in
  two places; the invoice + Print picker and Quick Sale Printing tile
  read the same list, so they follow the edit.
- The **Services List now shows non-printing services only**
  (`nonPrintingServices()`), with a hint that printing prices live on
  the Printing tab. Adding a service there now has a Category picker
  (incl. Printing); adding a Printing service shows the toast "its
  price lives on the Printing tab."
- **Scanning stays out of printing everywhere** (price list, picker,
  history) — it lives under Online Services.

### 2. Quick Sale — Products tile — BUILT
- 5th tile **Products** beside Services, Printing, Transactions, Load.
- Search by name or code (e.g. `AES-1001`) or scan; price auto-fills
  from Stock, type qty, total auto, Save. Full payment list
  (Cash default — same 7 pockets as the invoice).
- Money goes to the picked pocket + Sales (profit = sell − buy), stock
  quantity decreases, and the sale appears in Sales/Invoices history.
  No customer needed. Refuses the sale if qty exceeds stock on hand
  (Save disabled + "Not enough stock — you have X, you tried to sell
  Y."). Delete of the sale restores stock (existing
  `deleteRecord('sales', …)` path).

### 3. Invoice — Load / Online buttons — BUILT
- The bare note "Load and Online transactions are NOT invoice lines"
  is **gone**. In its place: two small buttons **📱 Load** and
  **💸 Online** that push the Load form and the Online Transactions
  form (`pushStorePage`, so the StoreScope fix covers them), plus one
  short line under them: "Load and Online are recorded on their own
  pages."

### 4. Invoice — + Custom line + per-line price edit — BUILT
- New **+ Custom** button beside + Product / + Print / + Service.
  A custom line has: free-text Item Name, Price (editable), Qty
  (editable). Total = Price × Qty.
- It saves on the invoice, into Sales (type `custom`, ledger group
  `sales`, profit = amount) and into the money ledger — but it does
  **NOT** create a permanent service and never touches stock.
  `createInvoice` groups custom lines into the `sales` group; the
  self-heal invoice-group backfill counts them too.
- **Per-line price edit on every line** (Service / Product / Print /
  Custom): tap the price or the qty on a line to change it. Changing a
  line's price changes ONLY that invoice, never the Services List or
  Stock price (verified in tests). Hint under Items:
  "Line prices are per-invoice only — changing one never changes the
  Services List or Stock price."
- Delete-reversal handles custom lines: deleting the invoice removes
  its custom sale + ledger rows by invoiceNo; deleting a standalone
  custom sale reverses its ledger row (existing paths — no new code
  needed, covered by tests).

### 5. App invoice formats — BUILT
- The invoice preview (still FIRST, form below, sticky bottom bar
  with Total + Save) gets a format picker: **Classic, Minimal,
  Professional, Text, Thermal** — preview updates live.
  - **Classic**: navy header bar (shop name / address / phone),
    invoice no + date, customer, lines, Total / Paid / Due.
  - **Minimal**: clean white, thin header, compact rows.
  - **Professional** (default — matches the web's default tab): full
    designed invoice — navy header block, Bill To + Date & Payment
    boxes, numbered table with Unit Price / Qty / Amount, subtotal /
    discount / paid / TOTAL / due box, ✓ PAID / ✗ UNPAID stamp,
    thank-you footer.
  - **Text**: the plain monospace invoice text (same text the
    WhatsApp button shares).
  - **Thermal**: the 24-character receipt (same text as web),
    plus **Thermal Print** and **Thermal PDF** buttons.
- **Thermal PDF**: saves/shares the same thermal receipt as a narrow
  80mm PDF (`pdf` + `printing` packages, Courier font).
- **Thermal Print**: CUT (see below) — the button shows the exact
  message "No thermal printer paired — use Thermal PDF instead" and
  offers Thermal PDF.

## Cuts / known limitations
- **Thermal Print to a real Bluetooth printer: CUT.** No Bluetooth
  printer plugin is wired into this build, so there is no paired
  printer to send to. The button implements the specified no-printer
  path (message + Thermal PDF offer) and is covered by a widget test.
  Wiring a real Bluetooth thermal printer (plugin + pairing UI +
  permissions) is a separate, untested-on-hardware job — it needs the
  user's printer in hand.
- Discount: unchanged (negative-price 'Discount' product line at save).
- 'Save this customer permanently' unticked: invoice saves as Walk-in.
- Udhar payments have no delete (unchanged).
- Clear All wipes the default Services List (incl. the Printing price
  list) and the seed flag stops it coming back — documented, not
  changed (needs the user's call).

## Verification
- `flutter test`: **207/207 passed** (191 baseline + 16 new in
  `test/port_v16b_test.dart`). Local SDK: Flutter 3.50.3 / Dart 3.14.3
  (upgraded from the stale 3.35.6 so `pubspec`'s `sdk: ^3.13.0`
  resolves; CI pins 3.47.7 and is the authority).
- `flutter analyze --no-fatal-infos`: **0 errors, 0 warnings, 51 info
  lints** — 34 `use_build_context_synchronously` (same count/kind as
  the v1.1.0+5 baseline) + 17 `deprecated_member_use` for
  `package:flutter/material.dart`, a Flutter 3.50 novelty CI's 3.47.7
  does not report.
- `dart format`: **clean** (0 changed, CI checks it too).
- New tests: `test/port_v16b_test.dart` (store + widget tests for all
  five parts, incl. the StoreScope regression for the new pushed
  pages: shell shortcut → Invoice → Quick Sale → Products).
- Two pre-existing tests were updated for deliberate behaviour
  changes (not regressions): the Print-picker test's "read-only"
  text → the new adjustable-price note, and the Invoice-preview
  test's scroll/tap for the taller Professional preview. Two
  home-shortcut Printing tests were updated to scroll past the new
  price-list card (the old `find.byType(Scrollable).last` scroll
  target breaks once the search field builds its own inner
  Scrollable — documented in the tests).
- MainActivity.kt present; minSdk 24, targetSdk 36; Firebase Android
  wiring untouched (GOOGLE_SERVICES_JSON secret; CI writes it).
- CI: **run 49066687096 — SUCCESS** (2026-12-13, Flutter 3.47.7):
  https://github.com/emadkhan031192/afzal-shop/actions/runs/49066687096
  — format ✓, analyze ✓, tests ✓, split-per-ABI debug + release
  builds ✓, all artifacts uploaded. (Only annotations: Node.js 20 /
  setup-java v4 deprecation warnings — not failures.)
- Commit: **9381020** on `main`
  (https://github.com/emadkhan031192/afzal-shop, public).
- APKs (same run — download from the run page above, artifacts
  section; sizes verified by download + zip-integrity check, all
  contain versionName 1.1.0, versionCode 8):
  - **arm64 debug** (`afzal-shop-android-apk-arm64-v8a-debug`):
    artifact zip 68,031,478 B (68.0 MB) / APK file 107,023,868 B
    (107.0 MB).
  - **universal debug** (`afzal-shop-android-apk-debug`): artifact zip
    100,576,944 B (100.6 MB) / APK file 189,796,820 B (189.8 MB).
  - **arm64 release** (`afzal-shop-android-apk-arm64-v8a-release`,
    debug-signed): artifact zip 14,731,109 B (14.7 MB) / APK file
    28,713,487 B (28.7 MB).
  - Local verification copies: `~/workspace/apk-v16b/`.

## Still UNTESTED (state plainly)
- **Live install/open of this build on the user's Vgotel Note 23.**
- **Live sign-in/sync** (Firebase Android is wired, but no live
  sign-in was done here).
- **Live thermal print with a real Bluetooth printer** — Thermal Print
  can only be proven with his printer paired (see cut above).
- **Live money flows** on the phone (Quick Sale Products, custom
  lines, price edits) — store + widget tests pass, but no one has
  tapped through them on the device yet.
- Live browser check of web v16b is also still open (Phase 1 note).

## Test for the user (APP)
1. App Quick Sale → Products → pick a stock item, qty 2 → check
   stock −2 and Cash +total.
2. App Invoice → tap Load / Online buttons → they open those forms.
3. App Invoice → + Custom → type any name + price + qty → save,
   check it is on the invoice and in Sales.
4. App Invoice preview → switch format to Thermal, tap Thermal PDF →
   check the PDF looks like a receipt; tap Thermal Print with no
   printer → check it says no printer paired and offers Thermal PDF.
5. App Printing tab — check the price list grouped Photo/Colour/B&W,
   tap a price and change it, check the invoice picker follows it.
