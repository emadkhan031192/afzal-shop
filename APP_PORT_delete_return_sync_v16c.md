# Port: delete / customer-return / sync + web-vs-app gap — app v1.1.0+9

Port of web v16.1 (same three faults the user reported 2026-12-12/13).
Web fix verified first: 42 + 186 + 141 + 77 jsdom assertions green.
App: `flutter test` 213 passed (207 + 6 new), `flutter analyze` 0 errors.

## What was actually broken (one line each)

1. **Delete kept money/profit** — `deleteRecord('sales', …)` had an
   explicit `hasInvoice` early-return: "Money stays with the invoice
   (it still charges the customer); only the history row goes." So
   deleting the Rs 1,000 custom "lock" sale removed the row and reversed
   nothing.
2. **Customer return did not restore stock** — a web-created product
   sale has no `productId`/`invoiceNo` (stock link lives in `items[]`),
   so the app's ledger lookup (`recordId`/`ref == id`) and stock restore
   (`productId`) both missed; and a product deleted from Stock meanwhile
   made the qty vanish silently.
3. **Sync felt slow / totals diverged Rs 2,600** — the app read
   Firestore ONCE at startup (no listeners), so a sale on the web never
   reached it; and it counted only app-shaped ledger rows
   (`cashDelta`/`profitDelta`), blind to web-shaped rows
   (`cash`/`profit`) — web Cash 9,800 vs app Cash 12,400 while both
   pills said "Synced".

## The fix (app)

- **One ledger, two shapes.** `_txnCash` / `_txnProfit` / `_txnLoadBy`
  / `_txnAcctBy` read either shape (native field wins, never sum both).
  Used in `_ledgerCashSum`, `_ledgerLoadSum`, `_ledgerAccountSum`,
  `_ledgerProfitSum`, `dayOpening`, `monthProfit`, `categoryReport`,
  `describeDelete`, `_rowAmount`. `_postLedger` dual-writes both
  shapes; `_refreshDerived` also writes `money['base']` (web mirror);
  `_loadFromFirestore` adopts web-shaped `base` when `cashBase` is
  absent. True Cash = base 9,800 + all legs 2,600 = **Rs 12,400**,
  Total **Rs 14,400** — the app was right; the web was blind to
  app-shaped legs (its own fix counts them now, so both converge).
- **Delete reverses by linked record id.** `_reverseInvoiceLineShare`
  reverses a sale's share of its invoice group rows
  (allocPaid-proportional, same rule as web) and removes the line from
  the invoice (shrinking total/paid/due), so the self-heal can never
  re-post it. Exact `invoiceNo` match first, then the web's fuzzy
  date+customer+name+total match for web-created sales.
  `_findInvoiceForSale` + `_invLines` (`lines` or `items`, `kind` or
  `cat`) let the app read web invoices. Heal invoice backfill now
  refuses to fire unless surviving sale records still cover the group
  total (Pending service order excepted).
- **Customer return = stock back, orphan-safe.** `_restoreSaleStock`
  gathers candidates from `items[]`, `productId`/`qty`, and the invoice
  line (deduped). `_restoreStockQty` increments the row, or re-creates
  it with its ORIGINAL id when the product is gone from Stock — the
  tombstone is lifted deliberately (the return is a new fact, not a
  stale snapshot), so the next sync cannot drop the returned row.
  `createInvoice` now writes BOTH `lines` and `items` on the invoice
  and `items[]` on product sale records; Quick Sale Products
  (`sell.dart`) stamps `productId` + `items[]` on the sale record.
- **Instant totals + honest pill + live convergence.** Local
  add/update/remove already updated lists + `notifyListeners()` before
  the Firestore await (totals move in the same instant). New:
  `_pendingWrites` counter (incremented before each Firestore write,
  decremented in `finally`, also in `adjustStock`, `_saveProfileDoc`,
  stock re-create); `SyncStatus.saving` + `syncStatusFor(pendingWrites:)`;
  pill shows **"Saving…"** (blue) while a write is in flight.
  Real-time listeners per collection + profile doc
  (`_startListeners`, after init's heal; `hasPendingWrites` echo
  guard; `applyRemoteSnapshot` tombstone guards) so a sale on the web
  reaches the app without a restart, and vice versa.
- **Delete dialog** (`describeDelete`) is now share-aware and says
  stock first, e.g. "Stock +2 back. Cash − Rs 600, Total − Rs 600,
  Profit − Rs 600. This cannot be undone." Custom/service/print lines
  never claim stock back.

## Still untested (state plainly)

- Live delete on the user's real data, live customer-return stock
  restore, live sync speed on his connection / Vgotel Note 23.
- Live web↔app convergence on real Firestore data (the Rs 2,600 gap
  is proven in code + tests against his exact figures; the remaining
  ~Rs 760 of December cash movement neither side's Cash box explains
  needs the live ledger to resolve — possibly a non-default pocket
  such as 'Bank').
- App Dashboard Primary Profit Rs 1,000 (today only) vs Reports Profit
  Rs 2,990 (month) is a date-scope difference, labelled clearly — not
  a bug. Reports are internally consistent: Revenue 3,360 =
  1,600 + 1,560 + 200; Profit 2,990 = 1,230 + 1,560 + 200.

## Test for the user (APP, after installing the new APK)

1. Sales — note Month Revenue/Profit, delete the Rs 1,000 "lock"
   custom sale → check Revenue 2,360 / Profit 1,990 immediately.
2. Sell a product (qty 2) → check stock −2, then delete that sale →
   check stock +2 back and money down.
3. Add a sale → check the money boxes change the instant you tap Save,
   before the pill says Synced; the pill must show "Saving…" then
   "Synced".
4. Same three checks on the web (newest downloaded v16.1 copy — look
   for the "Shop v16.1" tag in the sidebar; an old "(13)" download runs
   old code even though data syncs).
