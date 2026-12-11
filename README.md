# Afzal E Services Shop

Offline-first Flutter shop app for **Afzal E Services** — Near NADRA, Garhi
Kapoora, Kot Doulat Zai, Mardan — phone 03161185662. Brand: Navy `#1C1B2E`,
Green `#5ABF93`, Orange `#F05028`.

Replaces the v15 single-file HTML system
(`Afzal_E_Services_v15_sync_mobile__2.html`) with a real mobile app on the
same Firebase project. All v15 behaviour is preserved: Dashboard, Service
Orders, Sales, Services List, Printing, Mobile Recharge (Jazz / Telenor /
Zong / Ufone), Online Transactions (Easypaisa / JazzCash / Bank — send
Rs 10/1000, withdraw Rs 20/1000), Stock, Invoice, Cash, Expenses, Customers,
Vendors, Reports.

## Firebase

Project: **afzal-shop-a49ad** (existing — no new project). The app
initialises Firebase in Dart with `FirebaseOptions` (no
`google-services.json` in the repo). Same email/password Auth as v15.
Firestore data lives under `users/{uid}/`: `stock`, `sales`, `orders`,
`todos`, `customers`, `cashDays`, `expenses`, `vendors`, `rechargePkgs`,
`etxns`, `printing`, plus `shopProfile/main`. Rules in `firestore.rules`
are owner-only (`request.auth.uid == userId`).

Offline-first: `Settings(persistenceEnabled: true)` — the app works without
internet and syncs later. A clearly-labelled **offline demo mode** on the
login page stores data only on the device (nothing is faked as synced).

## Money rule (v15, fixed)

Online transactions and mobile recharge: the **full sent amount is
turnover, only the commission is profit** (send Rs 10 / Rs 1,000, withdraw
Rs 20 / Rs 1,000 — editable in Online Transactions). The dashboard shows
Turnover and Profit separately for online/recharge.

## Features

- **Home / Dashboard** — Today Revenue, Month Profit, Pending Orders, Low
  Stock, 7-day revenue bars, Top Services.
- **Sell / Quick Sale** — search + QR/barcode scan (mobile_scanner) to add
  products; add service, printing, recharge, online-txn rows; total,
  advance, discount; Cash / Easypaisa / JazzCash / Bank. Saving creates
  sale(s), deducts stock, updates the customer, and creates a Pending order
  + to-do when a service item is not fully paid.
- **Stock** — list, search, category filter, add/edit (name, brand,
  category, buy, sell, qty, IMEI/serial), Low Stock (qty ≤ 2) badge, Dead
  Stock (no sale in 90 days), Stock-In (scan + qty + vendor), Stock Count
  (scan shelf QRs, scanned X/Y, Finish shows the missing list).
- **QR label printing (A4 PDF)** — per-product print with copies 1/2/5/10,
  print a whole category, or Print ALL. Labels merge onto A4 pages in 3
  layouts: Small 40/page (5×8), Medium 24/page (3×8, default), Large
  12/page (3×4). Live A4 preview with page count (e.g. "42 products =
  2 pages at 24/page"), checkbox selection with Search / Category /
  Select All / Select Category / Clear, optional cut guides, and Share PDF
  + Print buttons (real multi-page A4 PDF via `pdf` + `printing`). Each
  label has the QR (AES-#### code), product name, code, sell price in Rs,
  and "Afzal E Services". Empty selection produces no blank PDF.
- **Orders** — Pending / In Progress / Completed filter, status change,
  Online Apply tracker per order (job name, last date, CNIC, docs received,
  fee paid, applied). Marking Completed twice never creates a duplicate
  sale (duplicate-sale guard on `orderId`).
- **Services + To-Do List** — checkbox tasks (customer, service, price),
  priority High/Med/Low, filters Today / All / Done / Tomorrow, progress
  bar "X/Y done", Add task, "Add Order to To-Do". Creating an order
  auto-adds a to-do; ticking a to-do done offers to mark its linked order
  Completed (then the Thank You flow opens).
- **Customers + Khata** — Balance Due, collect payment, WhatsApp reminder
  (wa.me).
- **Cash Register** — Opening, Income, Expenses, Closing. **Close Day saves
  a `cashDays/{date}` record with the closing amount and locks that day**
  (the v15 toast-only bug is fixed).
- **Expenses, Vendors + ledger, Printing** (editable rate card: B/W,
  Colour, A4, Photo, Photocopy + more), **Recharge** packages + bonus,
  **Online Transactions** with editable per-provider commission settings.
- **Reports** — date-range filter, Revenue vs Profit, by source, Export
  JSON/CSV via share.
- **Settings** — shop name/address/phone/tagline (saved to `shopProfile`,
  shown on invoices/cards), Backup Export JSON, Restore.
- **Thank You Cards** — auto-popup when an order is marked Completed or an
  invoice is Paid. 3 templates: Classic Navy/Green, Minimal White (Urdu
  line "Shukriya! Dobara tashreef layein."), Premium Gold. Customer name,
  order no, total, date auto-filled. Preview, then Send on WhatsApp: the
  card is captured (RepaintBoundary → PNG) and shared, with a wa.me text
  fallback. The chosen template is saved on the order for resend.
- **Seed data on first run** (only if collections are empty): the 9 v15
  services (Videography, Digital Marketing, Social Media Designing,
  YouTube Thumbnail, CV Designing, Online Apply, Photo Printing,
  Photocopy, Scanning) with price 0, stock categories, printing rate card
  (rates 0 — the shop sets its own; no prices invented).

## How CI builds it

GitHub Actions (`.github/workflows/build-apk.yml`) runs on push to `main`,
PRs, and manual dispatch: `flutter pub get` → `dart format` check →
`flutter analyze` → `flutter test` → `flutter build apk --debug` → uploads
the debug APK artifact. **Debug only — no signing secrets, no AAB job.**
Flutter 3.47.7, Java 17.

## Install / sign in / test

1. Install the debug APK from the CI artifact (or `flutter build apk
   --debug` locally).
2. Open the app, sign in with the same email/password as the v15 shop
   (Firebase Auth, project afzal-shop-a49ad). No account? Use "Continue in
   offline demo mode" to try it locally — demo data never syncs.
3. Test: add a product in Stock (it gets code AES-1001), scan it in Sell,
   save a sale, check Home numbers; create a service order, mark it
   Completed in Orders and check the Thank You card; print QR labels from
   Stock → QR Labels and check the A4 page count; close the day in Cash
   Register and confirm the day locks.
4. Deploy Firestore rules: `firebase deploy --only firestore:rules`
   (project afzal-shop-a49ad).

## Untested on a live device

QR/barcode scanning, WhatsApp image share, live Firebase sync with the
user's real account, and live printing must be tested by the user on a real
phone/printer. The debug APK build, analyzer, and unit/widget tests were
verified on this machine (see the build report).
