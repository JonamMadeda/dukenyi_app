# Nerea Shop

Nerea Shop is a Flutter shop app. Shop data is stored locally on the device
or in the browser's IndexedDB. Clearing browser site data or removing the app
can remove the local records. Cash and M-Pesa are manual payment labels.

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
`nerea_shop.db` is preserved. Demo data lives in `nerea_shop_demo.db`.
The mode flag selects the local database and seed source. A future backend
can implement `ShopStore` and be passed to `NereaShopApp`.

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
