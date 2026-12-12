# App fix — profit + old history (v1.1.0+6)

Date: 2026-12-12. Repo: emadkhan031192/afzal-shop, branch main.
Version bump: 1.1.0+5 → **1.1.0+6**. Web v16 is the reference; the bugs
below are all in the APP code — the port notes (APP_PORT_v16.md) claimed
the self-heal and deletes were complete, and they were not.

User's live numbers used throughout: Cash 9,800, Load 2,000, Total
11,800; Earned 450, Spent 3,000, Primary Profit 450, Profit after
expenses −2,550; a stuck Rs 120 load bonus and a stuck Rs 200 printing
amount.

## BUG 1 — Profit still wrong

### Root cause (one line)
The self-heal double-posted print-job money, kept unlinked
`sale`/`service` ledger rows unconditionally, and let fuzzy
same-date/same-amount matching adopt orphans onto a same-day twin's
record — while the backfill re-posted money for records whose invoice
was already deleted.

Four concrete faults, each reproduced in a failing test first
(`test/profit_history_fix_test.dart`, probes in the pre-fix run):

1. **Backfill double-post (the Rs 200).** `quickPrint`/`linkedPrint`
   create job + sale record + ONE `PRT-<jobId>` ledger row. The
   standalone-sale backfill only checked for a row with
   `recordId == saleId`, so on open it posted a SECOND `SL-<saleId>`
   row for the same job: Earned 200 → 400, Cash +200. Deleting the
   job removed the PRT- row and the sale record but not the SL- row,
   leaving a stuck Rs 200 orphan. Fixed by `saleHasLedger()`: a sale
   counts as posted when a row links to the sale OR to its print job,
   and the print-job backfill skips a job whose sale already has a row.
2. **Unlinked `sale`/`service` rows never pruned (the Rs 120).** The
   old prune only pruned a `sale` row when it named a deleted
   invoice, and a `service` row only via `recordId`/`SL-` — an
   orphan bonus/sale profit row with `recordId` → deleted sale was
   kept forever ("cannot prove them orphan"). Fixed: phase-1 exact
   linking — a row is kept only if its `recordId`/`ref`/`invoiceNo`
   resolves to a record that still exists.
3. **Fuzzy adoption (both).** The old `_find*ForTxn` / printing
   six-source check matched ANY record with the same date + amount,
   so a deleted Jazz 5000 buy hid behind a re-bought twin, and a
   deleted Rs 200 print hid behind another Rs 200 print that day.
   Fixed: phase-2 one-to-one claiming — an unlinked row survives
   only while matching records outnumber already-kept rows for that
   signature, and it claims one specific record (stamped onto the
   row).
4. **Backfill resurrection.** An `RCH-` sale record left behind by
   an invoice delete got its money re-posted on open (Rs 1,000 cash,
   load −990 in the probe). Fixed: orphan records (sale/job/etxn/
   order/to-do whose parent invoice/record is gone) are pruned
   before any backfill, and the RCH/etxn backfills skip rows whose
   invoice is gone.

Also fixed in the same pass: `deleteRecord('printing')` now removes
the SL- rows of the job's sales as well as the PRT- row; two ledger
rows on one record are deduped in the heal (canonical ref wins).

### Before / after (user's numbers, test `BUG 1` first case)
- Before heal: Earned 770 (450 legit + 120 stuck + 200 stuck),
  Profit after expenses −2,230.
- After heal: Primary Profit **450**, Profit after expenses **−2,550**
  (Spent 3,000 still there), Cash 7,250, Load 2,000, Total 9,250.
- After deleting the Rs 3,000 expense: Spent 0, both profits **450**,
  Cash 10,250, Total 12,250. A second heal changes nothing.

No price, rate or money rule changed. Profit is still ledger-only
(`earnedOn` / `profitOn`); Cash/Load/Online/Total are still
base + ledger on every read.

## BUG 2 — Old history still showing

### Root cause (one line)
Deletes were tombstoned locally but the tombstones could be wiped by
a stale server profile, there was no clear-all at all (so cleared
data had nothing stopping a snapshot re-apply), and orphan records
were never pruned — so a snapshot, a restore, or the backfill brought
deleted/cleared history back.

Concrete fixes (`lib/data/store.dart`):

- **New `clearAllShopData()`** (+ Settings → Backup → Danger zone →
  "Clear all shop data", with confirm dialog): tombstones every id,
  bumps a clear sequence (`clearSeq`, stamped on the profile doc),
  wipes every local list, resets all money bases to Rs 0, deletes
  every Firestore document in every collection, re-creates the four
  default online accounts empty. The built-in Services List (the
  Printing price list) is deliberately kept — wiping it would leave
  Quick Sale / invoices with nothing to pick until every price is
  re-added by hand.
- **New `applyRemoteSnapshot()`** — the ONE place a snapshot may
  re-enter the store; `_loadFromFirestore` and restores go through
  it. It drops tombstoned ids, drops a whole snapshot whose clear
  sequence is older than the local one (pre-clear data), and adopts a
  newer clear sequence by wiping locally first.
- **Tombstone hardening:** `_loadFromFirestore` and `restoreJson`
  now UNION server/backup tombstones into the local set instead of
  replacing it; `_saveProfileDoc` always writes the current
  tombstones + clear sequence, so a stale store can never overwrite
  them away; `add()` refuses a tombstoned id; `retrySync()` runs the
  self-heal after re-applying a snapshot; `restoreJson` deletes
  tombstoned docs on the server instead of pushing them back.
- **Orphan-record prune on open** (inside `moneySelfHeal`, before
  backfill): sales / print jobs / etxns / orders / to-dos whose
  parent invoice (or load txn / etxn / job / order) is gone are
  removed + tombstoned, so they never render and never re-post money.

Covered stores/collections: sales, expenses, printing, loadTxns,
etxns, invoices, orders, todos, customers, stock, vendors,
cashDays, moneyTxns, onlineAccounts, rechargePkgs, services (via
profile doc tombstones for service ids).

## Verification (local SDK, Dart 3.13.5 — CI uses Flutter 3.47.7)
- `flutter test`: **189/189 passed** (181 pre-existing + 8 new in
  `test/profit_history_fix_test.dart`: 5 profit, 3 history).
- `flutter analyze --no-fatal-infos`: **0 errors, 0 warnings,
  34 info lints** (same count/kind as before — all pre-existing
  `use_build_context_synchronously`).
- `dart format`: clean.
- MainActivity.kt present; minSdk 24, targetSdk 36; Firebase guard +
  Continue Offline, auto-sync, QR inventory/printing, Thank You
  templates + WhatsApp, StoreScope fix, Dashboard B+C, Invoice tabs,
  Transactions tile + insufficient-funds guard, delete reversal,
  monthly shop expenses, Add Cash, font options, hide number /
  Sign Out — untouched.

## Still untested (state plainly)
Live install/open of THIS build on the user's Vgotel Note 23 with
his real signed-in account. The stuck profit/history can only be
proven gone when he opens it signed in (the self-heal runs on open
and the ledger wins over stored balances). Back up (Settings →
Backup → Export JSON) before opening if he wants a safety net.
