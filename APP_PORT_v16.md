# App Port — Web v16 → Flutter (v1.1.0+5)

Port of all approved web v16 changes into the Flutter app. Web is the source
of truth; this file records what was ported and the decisions made.

## Money engine (single ledger)
- `moneyTxns` is the single source of truth. Cash, Load, Online, Total,
  Earned, Spent, Profit, By-category, Reports, Cash Close are ALL computed
  from ledger + base on every read. Stored balances that disagree are
  overwritten (ledger wins). One-time migration seeds base from legacy
  stored balances (flagged `ledgerMigrated`).
- Deletes by linked record id (`deleteRecord` / `describeDelete`); invoice
  delete removes linked sales/prints/orders/to-dos/etxns and restores stock;
  customer/stock/service deletes never delete invoices/sales (dialog counts
  usage). Closed-day delete allowed with a warning.
- Self-heal on open prunes orphan ledger rows of every kind (printing via
  the six-source check), backfills missing rows, drops legacy opening rows.
- Cash Close is computed from the day's ledger and never overwrites
  balances. Opening edits change base only (no ledger row, no double count).
- Invoice online + recharge lines post money; order completion posts even
  when collect == 0 (amount = collect — fixes double-counted Total Spent).
- Withdraw cash leg corrected to `-(amount - fee)` per the web reference
  (was `-(amount + fee)`, which made Total Money lose the fee).
- Send fee: Rs 10 per Rs 1,000 → Send Rs 1,500 costs Rs 15 (Cash +1515).
  (The brief's "Cash +1510" holds for Rs 1,000, not Rs 1,500.)

## User's exact case (verified in tests)
9800/2000/11800 → buy load 5000/5120 → Cash 4800, Load 7120,
Total 11920, Earning +120 → delete the buy → 9800/2000/11800, Earning 0.

## Ported features
1. Dashboard B+C: 4 big buttons, Total hero, view toggle
   Current/With expenses (persisted), pockets, Today (both profit lines),
   By category + Best today, Needs attention, Recent 5, revenue + by-source
   charts (drawn, no chart package).
2. Two views + Primary/Secondary Total & Profit. Secondary = Primary −
   this month's UNPAID monthly shop expenses (NOT clamped at 0).
3. Invoice two tabs: Invoice (Saved customers picker, all 7 payment
   pockets with balance shown, preview FIRST, sticky bottom bar) +
   Quick Sale (Services / Printing / Transactions / Load tiles).
4. Printing = history only; Services List is the single price list
   (B&W print L 20 / H 10 / M 13, Color Printing L 30 / M 25, Photocopy 10,
   4×6 Photo 80, A4 Glossy 180, Passport 150; Scanning 20 under Online
   Services). + Print picker: Printing category only, grouped
   Photo/Colour/B&W, price auto-fills read-only, qty typed.
   Flat: Total = pages × rate (B&W 20, Colour 30, single/duplex same).
5. Transactions tile (was Easypaisa): pick account first, Send/Withdraw,
   fee auto.
6. Online Set Balance (base only, replacing not adding) + insufficient-
   funds rejection: "Not enough in <Account> — you have Rs <balance>,
   you tried to send Rs <amount>." Money INTO an account is never blocked.
   Cash in Shop is NOT checked. Note: 'Bank' has no seeded row — the UI
   calls `addOnlineAccount(pocket)` before saving so Bank money is counted.
7. Delete 🗑 on every list row with full money reversal + confirm dialog.
8. Monthly Shop Expenses (starts EMPTY): Paid ✅/❌ Not Paid per month,
   Mark Paid / Unmark, last 3 months history, Dashboard line.
9. Add Cash (source/amount/pocket/date/note) — ledger cash_in, counts as
   Earned, deletable with reversal.
10. Font options in Settings: Poppins (default), Syne, Outfit, Inter,
    System. No fonts are bundled — Poppins/Syne/Outfit/Inter fall back to
    the system font on a device without them. Only family changes.
11. Profile: "👁 Hide number / Show number" hides phone number + Sign Out
    only; menu stays. LoginPage phone line is NOT covered (no store access).

## Cuts / known limitations
- Discount: no discount param in `createInvoice` — implemented as a
  negative-price 'Discount' product line at save.
- 'Save this customer permanently' unticked: invoice saves as Walk-in
  (customer name kept nowhere).
- Udhar payments have no delete (Pay Udhar is a balance adjustment, not a
  ledger row in the app).
- Quick Sale Transactions fee field is display-only; the engine charges
  its own fee from shop rates.
- Clear All wipes the default Services List (incl. the Printing price
  list) and the seed flag stops it coming back — documented, not changed
  (needs the user's call).

## Verification (this build)
- `flutter test`: 181/181 passed.
- `flutter analyze --no-fatal-infos`: 0 errors, 0 warnings, 34 info lints
  (all `use_build_context_synchronously`, same kind as pre-existing).
- `dart format`: clean.
- MainActivity.kt present; minSdk 24, targetSdk 36; Firebase readiness
  guard + Continue Offline kept; StoreScope push fix kept + regression
  tests extended for the new pages.
