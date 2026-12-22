# Dukenyi

Dukenyi is a Flutter shop app. It is offline-first: the local database on
the device is the working copy, and sales are confirmed only after they
are saved locally. Three backup layers protect the records:

- **Rotating on-device backups** in a separate database file next to the
  live one (daily automatically, before upgrades/restores, or on demand),
  with automatic recovery if the live state is damaged.
- **Versioned cloud backups** in Neon Postgres: every snapshot push appends
  an immutable version (SHA-256 checked, generation-guarded against stale
  overwrites); the server prunes with a grandfather-father-son policy
  (30 days all, weekly for 12 weeks, monthly for 36 months, yearly).
  Signed-in devices union-merge sales instead of overwriting each other.
- **Event sync** between devices: every sale, sale return, restock, expense,
  void, product edit, adjustment, closing, and stock count is journaled on the
  device (persisted across restarts) and replicated as an append-only
  event with a server sequence cursor. Devices apply events idempotently,
  so owner and attendant phones converge record-by-record offline-first;
  snapshots remain the bootstrap/replacement path for fresh devices.
  Product catalog events are owner-only (enforced server-side).
- **User-exported files**: checksummed JSON backup (v2), separate sales
  and expenses CSVs, or one ZIP containing the full JSON backup and CSV
  ledgers for products, sales, returns, restocks, purchase orders, expenses,
  adjustments, closings and stock counts. Exports are readable and should be
  kept private.

The Backup and restore screen (Account → Shop tools) shows the last
backup time for each layer. Android Auto Backup includes the shop
database files and excludes the session/sign-in preferences.
Cash and M-Pesa are manual payment labels.
Sales retain the prices and operator identity used at checkout. Cash received
defaults to the exact total unless entered, in which case tender and change are
recorded; M-Pesa sales require a transaction
reference and an explicit received-payment confirmation. Owner discounts are
capped at 25% of the subtotal, with a reason required above 10%. Products can
store an optional SKU, barcode and category for POS search and scanning.
Owners can record item-level returns with a reason, refund method, and explicit
restocking choice; returns reduce net sales and cannot be combined with voiding
the same sale.

Before releasing a build with cloud backup enabled, apply the schema and
deploy the Function so the API and database agree:

```sh
npm run db:migrate                                  # shop_snapshot_versions etc.
node --env-file=.env.local scripts/verify-snapshot.mjs
node --env-file=.env.local scripts/prune-snapshot-versions.mjs
```

Demo data is disabled by default. Keep `SHOP_DEMO_DATA=false` for live
builds. To preview the electronics dataset locally, use
`--dart-define=SHOP_DEMO_DATA=true`; that build opens a separate,
versioned demo database. With Neon Auth configured, only accounts marked
as developers by the Function's `DEMO_ACCOUNT_ALLOWLIST` can open demo
data. Attendants inherit that access only when their shop owner is
allowlisted. If the dedicated variable is unset, the development
`OWNER_ALLOWLIST` is used. Demo stores are isolated by shop and do not
pull or push cloud snapshots; live accounts keep their normal live database.

## Two-phone drill (run once after install, and after server updates)

1. Build live (`SHOP_DEMO_DATA=false`), install on owner and attendant
   phones, sign in to each (attendant account created by the owner).
2. On the attendant phone (airplane mode on): record a sale and a
   restock. On the owner phone (airplane mode on): record a different
   sale and void an existing one.
3. Turn airplane mode off on both, open the app, wait for the sync
   status to show backed up.
4. Confirm both phones show **both** sales with correct stock, and the
   voided sale stays voided on both.
5. On the owner phone: Account → Shop tools → Backup and restore →
   Back up to cloud now. Confirm the cloud timestamp updates.
6. Uninstall/reinstall on one phone, sign in, and confirm the shop
   returns (snapshot + events bootstrap) before adding new records.

Release checklist: confirm the build is live (not demo), run
`flutter analyze && flutter test`, deploy the Function
(`neon deploy --env .env.local`) **before** shipping app builds that
depend on new endpoints, and run `npm run backup:check`.

## Operator backups (Phase 2)

Beyond the app-level backups above, an operator safety net lives outside
the app:

- **Encrypted dumps**: `npm run backup:dump` exports the shop tables,
  gzips and AES-256-GCM-encrypts them with `BACKUP_ENCRYPTION_KEY`
  (base64, 32 bytes, in `.env.local` — copy it into a password manager;
  without it dumps cannot be restored), and uploads to the private
  `dukenyi-backups` Neon Object Storage bucket with the same retention
  pruning. Schedule it weekly (Task Scheduler/cron).
  `npm run backup:check` downloads and decrypts the newest dump without
  changing anything; restoring (`scripts/restore-dump.mjs --apply`)
  additionally requires `CONFIRM_RESTORE_DUMP=YES` and a fresh Neon
  snapshot taken first. Dumps contain shop data and app profiles, not
  Neon Auth login accounts themselves — restoring into the same project
  is the supported path; a fresh project also needs accounts recreated.
- **Neon snapshots**: one manual snapshot (`dukenyi-phase2-baseline`,
  2026-12-22) exists — the free plan allows one and has only a 6-hour
  point-in-time window, and automatic schedules are paid-only, so this
  project intentionally does not depend on them. The long-retention
  guarantee is the app-level versioned snapshots (36-month monthly
  retention), the event journal, and the encrypted dumps above — all
  within free-tier limits. Server-side, events already rolled into a
  snapshot are pruned after 90 days and devices that were offline longer
  detect the gap and re-bootstrap from the snapshot; automatic snapshot
  pushes from devices are throttled (events replicate every change).
- **Admin backup health**: the admin Overview lists each shop's last
  cloud snapshot time and version/event counts (metadata only) and flags
  shops stale for over 14 days.

## Run

Install the [Flutter stable SDK](https://docs.flutter.dev/install), then run:

```sh
flutter pub get
flutter run
```

Select an Android or iOS device or emulator. iOS builds require macOS and Xcode.

The default demo mode creates at least 30 days of sample sales and restocks,
with matching product balances. It seeds the demo database once on first
launch. Summary and Sales use the same stored records.

To open the separate live-data database, run

```sh
flutter run --dart-define=SHOP_DEMO_DATA=false
```

The live database starts empty on a new installation. Existing data in
`dukenyi.db` is preserved. Demo data lives in `dukenyi_demo.db`.
The mode flag selects the local database and seed source. A future backend
can implement `ShopStore` and be passed to `DukenyiApp`.

```sh
flutter analyze
flutter test
```

## Structure

- `lib/theme/` contains the shared colors and Material 3 theme.
- `lib/models/` contains products, sales, sale items, restocks, summaries and roles.
- `lib/repositories/` defines repository contracts and the shared store interface.
- `lib/repositories/local_shop_store.dart` contains shop operations.
- `lib/repositories/persistent_shop_store.dart` saves those operations locally.
- `lib/repositories/seed/` contains the demo seed and the empty live seed.
- `lib/repositories/mock/` contains the test store.
- `lib/screens/` contains Stock Management, POS, Sales history and Summary.
  Stock Management includes the product list, restock forms with stock
  previews, and restock history.
- POS searches product names, SKUs and barcodes, supports scanner-style exact
  code entry, category and recent top-seller filters, and hides out-of-stock
  products by default. Cart quantities can be entered directly; stock warnings,
  payment safeguards and offline-sync recovery appear in the checkout flow.
- Sales history supports day, week, month, year, custom range and all-time
  filters, product or sale ID search, payment and status filters. Open a
  transaction to view its items and void it as the owner.
- The owner dashboard shows sales, items sold and products needing restocking.
  Financial details include gross and net profit, expenses and stock purchases.
  Record rent and other shop expenses from the Expenses action.
- The attendant dashboard provides POS and a read-only restock list. Sales
  history, expenses and stock editing appear in the owner view.
- Stock supports low-stock and out-of-stock filters. Stock movements include
  sales, restocks, voids and adjustments with their recorded reasons.
- `lib/widgets/` contains reusable UI components.
- `test/` contains store behavior tests.

In demo mode, use the account menu to preview Owner and Attendant. These are
role-specific views. The app does not yet identify individual users, and the
live launch currently opens the owner view. Data is stored in whole Kenyan
shillings.
