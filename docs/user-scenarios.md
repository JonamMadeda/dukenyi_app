# Dukenyi — Comprehensive User Test Scenarios

| Item | Detail |
|---|---|
| App | Dukenyi (Flutter shop app, offline-first, version 2.3.10+15 at time of writing) |
| Local data | Sembast on-device database (`dukenyi.db` for live data on a device — one shop is active per install, guarded by the active-shop sync check in SYNC-11; separate demo `dukenyi_demo_electronics_v1_<shopId>.db` per shop) |
| Cloud | Neon Postgres via Neon Functions (`src/index.ts`): versioned snapshots, append-only events, Neon Auth |
| Currency | Whole Kenyan shillings (KSh), no decimals anywhere |
| Roles | Owner, Attendant, platform Admin |
| Payments | Cash and M-Pesa are manual labels; there is no payment-gateway verification. M-Pesa safety is the required transaction reference plus an explicit "payment received" confirmation |

## How to use this document

1. Run scenarios in ID order within a section. Later scenarios assume the baseline data in §2 unless a scenario says otherwise.
2. Record for every run: build number and flavour (live `SHOP_DEMO_DATA=false` or demo `SHOP_DEMO_DATA=true`), device and OS, signed-in account and role, network state (online, airplane mode, throttled), and the sale references / product names used.
3. Priority: **P0** = release-blocking (money, stock, auth, sync, backup correctness). **P1** = important behaviour that must work before release. **P2** = edge cases, polish, and operator-only checks.
4. Type tags in the ID prefix: `LAUNCH`, `AUTH`, `ROLE`, `SUM`, `STOCK`, `RESTOCK`, `PO`, `ADJ`, `POS`, `PAY`, `SALES`, `RET` (returns, inside SALES section), `EXP`, `DAILY`, `TOOLS`, `BACKUP`, `SYNC`, `PERSIST`, `ADMIN`, `APP`, `API`, `E2E`.
5. Many store-level rules are already covered by automated tests in `test/` (see Appendix A). These scenarios are the **user-level** complement: real screens, real devices, file pickers, airplane mode, two phones, and cross-device convergence. Run the automated suite (`flutter analyze && flutter test`) alongside manual runs, not instead of them.
6. When a scenario fails, capture: steps, expected vs actual, screenshot or screen recording, app version, account email and role, whether the device was online, and any sale reference or product SKU involved. Do not paste real backup files or passwords into bug reports.

### Known product constraints testers must not file as bugs

- The AI chat tab is a UI placeholder: it always replies that the AI service is not connected yet. Scenario CHAT-01 verifies exactly that behaviour.
- Cash/M-Pesa become "confirmed" because the operator says so; the app never talks to a payment provider.
- An unprotected exported backup/ZIP is readable by anyone who has the file. Protection is the optional AES passphrase.
- Product CSV import in "Update existing" mode deliberately preserves existing stock quantities.
- Daily closing expected amounts exclude any opening cash float.

---

## 1. Test environments

| ID | Environment | Used by |
|---|---|---|
| ENV-A | Phone/emulator signed in as **Owner** (`owner@dukenyi.test`) | Most owner scenarios |
| ENV-B | Second phone/emulator signed in as **Attendant** of the same shop (`attendant@dukenyi.test`) | Role, POS-as-attendant, and all SYNC scenarios |
| ENV-C | Fresh device/emulator with no shop data (for bootstrap tests) | SYNC-05, LAUNCH-03 |
| ENV-D | Phone/emulator signed in as **Admin** (`admin@dukenyi.test`, the configured `ADMIN_EMAIL`) | ADMIN section |
| ENV-E | Airplane mode toggle on any device | Offline and SYNC scenarios |
| ENV-F | Spreadsheet viewer, text editor, clipboard viewer, ZIP tool | CSV/ZIP/backup-file verification |
| ENV-G | API client (optional, e.g. curl/Postman) with a valid user JWT | API appendix only |

There is no owner self sign-up in the app: owner accounts are created by the platform admin only (ADMIN-06; the server rejects unauthenticated/non-admin attempts on `POST /auth/register-owner` and `POST /admin/users`). The `OWNER_ALLOWLIST` env now only marks developer/demo owners. Attendants never self-register: the owner creates them in Shop tools → Attendant accounts.

## 2. Baseline test data (set up once per test cycle)

### 2.1 Accounts

| Account | Role | Notes |
|---|---|---|
| `owner@dukenyi.test` | Owner | Created by the admin; allowlisted for demo access only |
| `owner2@dukenyi.test` | Owner of a second shop | For cross-shop isolation (AUTH-12, SYNC-11, API-03) |
| `attendant@dukenyi.test` | Attendant in owner's shop | Created by the owner, not self-registered |
| `attendant2@dukenyi.test` | Second attendant, same shop | Optional, for multi-attendant sync |
| `admin@dukenyi.test` | Platform admin | Must equal server `ADMIN_EMAIL` |

All test passwords: at least 8 characters, e.g. `TestPass2026!`.

### 2.2 Products (create via Stock → Add product on ENV-A)

| # | Name | Buying (KSh) | Selling (KSh) | Opening qty | Low threshold | Target | SKU | Barcode | Category |
|---|---|---|---|---|---|---|---|---|---|
| P1 | Sukari 1kg | 700 | 900 | 24 | 5 | 20 | SUG-1KG | 6001001 | Grocery |
| P2 | Fresh Milk 500ml | 60 | 80 | 4 | 5 | 30 | MLK-500 | 6001002 | Dairy |
| P3 | Phone Charger | 800 | 1200 | 0 | 3 | 10 | CHG-01 | 6001003 | Accessories |
| P4 | Phone Cover | 300 | 550 | 15 | 5 | 20 | CVR-01 | 6001004 | Accessories |
| P5 | unga, unga 2kg (name contains a comma) | 120 | 150 | 10 | 2 | 8 | FLR-2KG | 6001005 | Grocery |

Expected starting state: P2 is low stock (4 ≤ 5), P3 is out of stock, P1/P4/P5 are healthy. P2's target (30) greater than its threshold satisfies the product rule.

### 2.3 Sales history to seed (record through POS, in this order)

| # | Items | Payment | Detail |
|---|---|---|---|
| S1 | 2 × Sukari 1kg | Cash, cash received blank | Exact-amount cash sale, total 1,800 |
| S2 | 1 × Phone Cover | M-Pesa, reference `QK123ABC45`, confirmation ticked | Total 550 |

After seeding: Sukari qty 22, Phone Cover qty 14, today's summary shows 2 transactions, total sales 2,350, cash 1,800, M-Pesa 550.

### 2.4 Resetting between sections

To return to baseline: restore the phone backup taken after §2.3 (BACKUP-02), or delete the app data / uninstall and re-create §2.2–2.3. Never reset a shop that another tester is syncing against mid-section.

---

## 3. Launch, bootstrap, demo vs live (LAUNCH)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| LAUNCH-01 | P0 | Cold start, signed-in owner, online | 1) Force-stop app on ENV-A 2) Relaunch | App opens Owner dashboard (Summary) with baseline data; green "Local" badge in the app bar; no spinner hang |
| LAUNCH-02 | P0 | Cold start offline, session exists | 1) Airplane mode on ENV-A 2) Force-stop and relaunch | Cached session restores; shop opens fully offline; a sync warning may appear only per SYNC-02 rules, data is usable |
| LAUNCH-03 | P0 | Fresh install, empty local DB, cloud has data | 1) Install on ENV-C, sign in as owner 2) Observe startup with slow network | Initial cloud pull runs (max ~15 s on the blocking spinner); baseline shop (products, sales) appears via snapshot + events without manual restore; app remains usable if the pull times out |
| LAUNCH-04 | P1 | Fresh live install, no cloud data, no demo flag | 1) Install live build, create owner via admin 2) Sign in | App opens an **empty** live shop (no demo products); Summary shows zeroed figures and empty states |
| LAUNCH-05 | P1 | Demo build, signed-out local preview | 1) Run debug build with `SHOP_DEMO_DATA=true` and no Neon config 2) Launch | App opens demo database (electronics dataset, at least 30 days of sales/restocks); app-bar badge reads "Demo"; data persists across restarts in the demo DB only |
| LAUNCH-06 | P1 | Demo isolation from live | 1) In demo build record a sale 2) Rebuild/run with `SHOP_DEMO_DATA=false` and sign in as the same developer owner | Live shop does not contain the demo sale; demo sale still present when returning to demo build; demo stores never pull/push cloud snapshots |
| LAUNCH-07 | P1 | Non-developer with demo build | 1) Sign in as a non-allowlisted owner on a demo build | App opens the live database, not demo data (demo access requires `isDeveloper` from the server allowlist) |
| LAUNCH-08 | P2 | Release build without Neon config | 1) Install a release build built without Neon endpoints 2) Launch | Locked screen "Sign-in is unavailable" with lock icon; shop data inaccessible; message advises installing the official app |
| LAUNCH-09 | P1 | Local DB open failure, retry | 1) Sabotage/corrupt the local DB on an emulator (lab only) 2) Launch, then fix the cause and tap Retry | Error screen "Could not open local shop data." with Retry; after fixing, app opens without data loss alerts; if a valid local backup exists it auto-recovers instead (PERSIST-03) |
| LAUNCH-10 | P2 | Role preview menu (preview builds only) | 1) In an unsigned demo/preview build tap the eye icon 2) Switch Owner then Attendant 3) Sign in as a real user and look for the eye icon | Preview switches role and resets to Summary tab; the preview control is absent for signed-in users |

## 4. Authentication and session (AUTH)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| AUTH-01 | P0 | Owner sign-in happy path | 1) Auth screen, Owner segment 2) Enter valid owner email/password 3) Submit | Routes to Owner UI; Summary tab selected (defaults to This month); shop data loads (bootstrap per LAUNCH-03 if fresh) |
| AUTH-02 | P0 | No owner self sign-up in UI | 1) Auth screen, Owner segment | No "Create account" tab or name/confirm fields offered; helper text says owner accounts are created by a Dukenyi administrator |
| AUTH-03 | P0 | Owner creation is admin-only (server) | 1) API client: POST /auth/register-owner with no token, then with an attendant/owner JWT, then with an admin JWT 2) ENV-G available | No token → 401; non-admin → 403 `admin_only`, no account created; admin → 201 and the new owner can sign in (see ADMIN-06) |
| AUTH-04 | P1 | Sign-in validation | Try each: (a) email without `@` (b) empty password | Messages: valid email required; password required. No network call succeeds with client-side errors |
| AUTH-05 | P1 | Sign-in validation and wrong credentials | 1) Email without `@` 2) Correct email, wrong password 3) Submit both | (a) "Enter a valid email address." (b) "Invalid email or password." (401). Fields stay editable; busy spinner clears |
| AUTH-06 | P1 | Password visibility toggle | 1) Type a password 2) Tap eye icon on/off | Password obscured/shown toggles; tooltip switches Show/Hide password |
| AUTH-07 | P0 | Attendant sign-in | 1) Attendant segment 2) Attendant credentials created by owner 3) Submit | Routes to Attendant UI: tabs are Summary, Restock list, Chat only; title "Attendant dashboard" |
| AUTH-08 | P0 | Attendant has no sign-up path | 1) Select Attendant segment | No "Create account" tab is offered; helper text says attendant accounts are created by the shop owner |
| AUTH-09 | P1 | Identity switching clears errors; role mismatch signs out | 1) Trigger an error on Owner sign-in 2) Switch to Attendant, then back to Owner 3) Submit attendant credentials on the Owner segment | Error clears on segment change; submitting the other identity's credentials ends that session immediately with a "switch segment" message and no stale cookie/profile survives |
| AUTH-10 | P0 | Suspended account blocked | 1) Admin suspends the attendant (ADMIN-10) 2) Attendant tries to sign in | "This account has been suspended. Contact your shop owner or Dukenyi support."; no session created |
| AUTH-11 | P0 | Auth user with no profile | 1) Create a bare Neon Auth user with no `app_users` row (developer/admin tooling) 2) Try to sign in | "This account is not linked to a shop yet. Ask the shop owner to create your attendant account." No shop opens |
| AUTH-12 | P0 | Session restore after app restart | 1) Sign in, kill app, relaunch online | Session restored silently (profile refetched); lands in the correct role UI; no auth screen flash that requires input |
| AUTH-13 | P0 | Session restore offline | 1) Sign in online, then airplane mode, kill, relaunch | Cached profile used; role/shop correct; app fully usable offline; sync resumes when connectivity returns |
| AUTH-14 | P0 | Expired/revoked session (401/403/404 on restore) | 1) Sign in, then invalidate the server session/profile (e.g. admin removes the user, ADMIN-12) 2) Kill and relaunch | Stored session cleared; app returns to the auth screen instead of opening the shop; local data untouched |
| AUTH-15 | P1 | Double-submit guard | 1) Tap submit twice quickly / press Enter repeatedly on password field | Single sign-in attempt; button shows busy state; fields disabled while busy |
| AUTH-16 | P0 | Sign out, clean | 1) Menu → Account → Sign out 2) Confirm | Returns to auth screen; relaunch shows auth screen (session cleared); signing back in restores the same shop |
| AUTH-17 | P0 | Sign out with unsynced changes | 1) Airplane mode: record a sale (pending event) 2) Account → Sign out 3) Read dialog, Cancel 4) Confirm sign out, sign back in online | Dialog warns the exact number of unsynced changes and that records stay on this phone; Cancel keeps session; after confirm + re-sign-in the sale syncs and reaches cloud/other device; no data loss |
| AUTH-18 | P1 | Sign out cancel keeps session | 1) Account → Sign out 2) Cancel | Stays signed in on the same screen; nothing changes |
| AUTH-19 | P1 | Duplicate email on admin onboarding | 1) Admin dashboard → Onboard with an email that already has an account | "That email already has an account."; no duplicate created |
| AUTH-20 | P2 | Auth screen offline / Neon waking, no session | 1) Airplane mode (or idle Neon), fresh install/no session 2) Try sign-in | Friendly transient message ("Could not reach Neon just now — it may be waking up… tap sign-in again"); no crash; retry in place succeeds once reachable, without restarting the app |
| AUTH-21 | P0 | Attendant→owner switch after failed login (no restart) | 1) Sign in as attendant, sign out 2) Owner segment, wrong password 3) Correct password | (b) "Invalid email or password." (c) Routes straight to Owner UI without closing/restarting the app |

## 5. Navigation and role permissions (ROLE)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| ROLE-01 | P0 | Owner tab set | 1) Sign in as owner | Bottom nav: Summary, Sales, Stock, Chat. POS is **not** a bottom-nav destination; it opens from Summary "Open POS" and Sales "New sale", and Summary stays highlighted while POS is open |
| ROLE-02 | P0 | Attendant tab set | 1) Sign in as attendant | Bottom nav: Summary, Restock list, Chat. No Sales tab, no Stock editing; app-bar subtitle on the stock tab reads "Restock list" |
| ROLE-03 | P0 | Shop tools visibility | 1) Owner: top-bar menu 2) Attendant: top-bar menu | Owner menu shows Account and Shop tools. Attendant menu shows Account only |
| ROLE-04 | P0 | Attendant cannot reach sales history/expenses | 1) As attendant, inspect Summary actions and menu | No Sales history, no Expenses action, no void/return controls anywhere; attendant Summary shows only "Record a sale" and the needs-restocking list |
| ROLE-05 | P0 | Attendant cannot edit stock | 1) As attendant open Restock list | Read-only list of low-stock products with quantities left; no Add product, Restock, Adjust, Edit, Import, or Orders actions |
| ROLE-06 | P1 | Attendant POS hides exact quantities | 1) Attendant opens POS 2) Owner opens POS, compare a tile | Owner tile shows "N available" / "N · Low stock"; attendant tile shows only "Available" / "Low stock" (no counts) |
| ROLE-07 | P0 | Attendant cannot discount | 1) Attendant POS: add items, open checkout | No discount field. (Server/store also rejects attendant discounts; see API-06 and PAY-09) |
| ROLE-08 | P1 | Account screen contents per role | 1) Menu → Account as owner, then as attendant, then as admin | Name/email, role badge ("Shop owner"/"Attendant"/"Administrator"), Shop ID (owner/attendant only), Shop data ("Local data"/"Demo data"/"Local preview"), app version with build number; admin sees no Shop ID/Shop data rows |
| ROLE-09 | P1 | Tab state preserved | 1) Open Stock, scroll, switch to Summary, return to Stock | Stock screen state (scroll/filter) is retained via the indexed stack; no flicker reload |
| ROLE-10 | P2 | Admin is not routed into a shop | 1) Sign in as admin | Admin shell opens (Overview/Users/Onboard); no Summary/Sales/Stock shop tabs at all |

## 6. Owner dashboard / Summary (SUM)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| SUM-01 | P0 | Today figures vs baseline | 1) Summary, period = Today | Total sales 2,350; 2 transactions; Cash 1,800; M-Pesa 550; items sold 3; range label is today's date |
| SUM-02 | P0 | Period switching | 1) Switch Report period Today → This week → This month → back | Hero figures, transaction count, range label, and previous-period comparison label ("vs yesterday" / "vs last week" / "vs last month") update consistently; when no previous-period data exists the change pill is hidden, not shown as 0% |
| SUM-03 | P0 | Cash vs M-Pesa split | 1) Record one more cash sale of 900 and one M-Pesa sale of 550 (with references) 2) Refresh Summary (Today) | Cash increases by exactly 900 and M-Pesa by 550; voided sales excluded (SUM-06) |
| SUM-04 | P1 | Net profit and gross margin | 1) Expand "Financial details" | Gross profit = Σ(selling − buying) over non-voided sales in period, minus profit reversal of returns; Shop expenses and Stock purchases shown separately; Net profit = gross profit − expenses, coloured green/red by sign; margin % = profit × 100 / total sales (0 when no sales) |
| SUM-05 | P0 | Expenses reduce net profit | 1) Record a Rent expense of 350 dated today (EXP-01) 2) Check Summary Today | Shop expenses 350 in Financial details; Net profit drops by 350; hero gross margin unchanged |
| SUM-06 | P0 | Voided sale excluded | 1) Void S2 (SALES-10) 2) Check Summary Today | Total sales drops by 550; M-Pesa drops by 550; transaction count drops by 1; items sold drops by 1 |
| SUM-07 | P0 | Returns reduce net sales and profit | 1) Record a return of 1 × Sukari from S1, refund 900 cash (SALES-14) 2) Check Summary | Total sales and Cash drop by 900; profit drops by the returned item's profit (200); Top sellers Sukari count drops by 1 |
| SUM-08 | P1 | Top sellers (max 5, net of returns) | 1) Sell more Phone Covers than Sukari today 2) View Summary | Top sellers ordered by net quantity desc (ties by revenue desc); products with net ≤ 0 excluded; each row shows units sold and revenue |
| SUM-09 | P1 | Needs restocking preview | 1) View Summary with baseline data | Lists up to 5 low-stock products sorted by quantity ascending, each with "N left" badge; "View stock" navigates to Stock; when none are low, empty state "All products are above their low-stock levels" |
| SUM-10 | P1 | Items sold and low-stock counts | 1) Compare stat cards with Sales/Stock screens | Items sold = Σ quantities of non-voided sales in period; Summary Low stock card counts every product at or below its threshold **including** out-of-stock (qty 0) products, while the Stock screen splits these into its Low stock metric (qty greater than 0 and ≤ threshold) plus its Out of stock metric (qty 0) — Summary low count must equal Stock (Low + Out) |
| SUM-11 | P1 | Recent sales preview | 1) View Summary | Up to 3 most recent non-voided sales in period with date, payment label, total; "View all" goes to Sales tab; empty period shows "No sales in this period" |
| SUM-12 | P2 | Empty shop summary | 1) Fresh live shop, open Summary for all periods | All figures 0; no crash on margin/change percent (division guards); empty states shown; Open POS/Stock/Expenses actions still work |
| SUM-13 | P1 | Quick actions | 1) Tap Open POS, Stock, Expenses in turn | POS opens; Stock tab selected; Expenses sheet opens (owner only) |
| SUM-14 | P1 | Attendant dashboard differs | 1) Sign in as attendant, open Summary | "Attendant dashboard", Record a sale button, Needs restocking list (all low products, sorted by qty asc, "N left"); **no** money figures, profit, top sellers, or expenses |

## 7. Stock management and products (STOCK)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| STOCK-01 | P0 | Add product happy path (with SKU/barcode/category) | 1) Stock → Add product 2) Fill baseline P1 values including optional details 3) Save | Product appears in Stock list; POS can find it by name, SKU, and barcode; opening-stock movement recorded |
| STOCK-02 | P1 | Add product defaults | 1) Add product leaving low-stock threshold and target untouched | Threshold defaults to 5, target to 10 (2 × threshold) |
| STOCK-03 | P0 | Add product validation | Try each: (a) empty name (b) non-numeric price/qty (c) target ≤ threshold (e.g. threshold 5, target 5) | "Complete all product fields."; screenshot shows the sheet stays open and nothing is saved |
| STOCK-04 | P0 | Duplicate SKU rejected | 1) Add product with SKU `SUG-1KG` (already used), and again with lowercase `sug-1kg` | "SKU or barcode is already assigned to another product." (case-insensitive); no duplicate created |
| STOCK-05 | P0 | Duplicate barcode rejected | 1) Add/edit a product reusing barcode `6001001` | Same rejection as STOCK-04 |
| STOCK-06 | P1 | Same product keeps its own SKU/barcode on edit | 1) Edit P1, change only the selling price 2) Save | Save succeeds; SKU/barcode/name unchanged in POS search |
| STOCK-07 | P1 | Optional fields clearable | 1) Edit P1, clear SKU, barcode, category 2) Save 3) Reopen edit | Fields empty on reopen; POS exact-code search no longer matches cleared codes; other products can now reuse the freed SKU |
| STOCK-08 | P1 | Length limits | 1) Enter a 65-character SKU (and repeat for barcode/category) | Input capped at 64 characters (maxLength 64); store also rejects longer values |
| STOCK-09 | P0 | Edit preserves stock quantity and cost basis | 1) Note P1 qty and weighted-average cost 2) Edit name, selling price, threshold, target (cost and qty fields are not shown on edit; current weighted-average cost is displayed) 3) Save | Quantity unchanged after edit; displayed cost unchanged; only catalog fields change; future sales use new selling price, past sales keep their snapshot prices (PAY-16) |
| STOCK-10 | P1 | Zero opening stock allowed | 1) Add product with opening qty 0 | Product created, appears as Out of stock, hidden from POS by default, opening balance movement of 0 recorded |
| STOCK-11 | P1 | Search inventory | 1) Type `milk`, then `MILK`, then a non-matching term 2) Clear with the × button | Case-insensitive substring match on name; non-match shows `No products match "term".`; clear restores full list to page 1 |
| STOCK-12 | P1 | Metric filters | 1) Tap Products / Low stock / Out of stock metric cards | Each filters the table and highlights the card; counts: Products = all, Low stock = qty > 0 and ≤ threshold, Out of stock = qty 0; heading and item count update |
| STOCK-13 | P1 | Sort orders | 1) Sort by Lowest stock first, Name A–Z, Highest stock first | Orders match labels; ties broken by name; page resets to 1 |
| STOCK-14 | P1 | Pagination | 1) Create enough products to exceed 15 rows (or use demo data) 2) Page forward/back | 15 per page; "start–end of total products" and "page / pageCount" correct; prev disabled on page 1, next disabled on last page; paging scrolls back to top |
| STOCK-15 | P2 | Empty states | 1) Fresh shop: open Stock 2) Filter Low with none low, Out with none out | "No products yet. Add your first product." / "No low-stock products." / "No products are out of stock." respectively |
| STOCK-16 | P1 | Stock conflict banner | 1) Create a ledger conflict (SYNC-14 oversell path or lab-seeded data) 2) Open Stock and POS | Red banner "N stock conflict(s) need review" on Stock; POS shows "Reconcile stock" tiles and a warning notice; selling that product is blocked until a stock count/adjustment reconciles it |
| STOCK-17 | P0 | CSV import, Add new mode | 1) Prepare CSV with the exported layout (`product_id,name,buying_price,selling_price,quantity,low_stock_threshold,target_stock_level,sku,barcode,category`) with 2 new valid rows 2) Stock menu (⋮) → Import products 3) Keep "Add new" 4) Import | Preview shows "2 to add · 0 to update · 0 with problems"; after import, message "Imported 2 product(s)."; both products in Stock and POS with file quantities |
| STOCK-18 | P0 | CSV import, Update existing preserves quantity | 1) Export or craft CSV row matching P1 by SKU with a different selling price and quantity 999 2) Import in "Update existing" 3) Import | Row previewed as Update; after import P1 selling price changed but quantity is the pre-import quantity, **not** 999 (stock changes only via restock/adjust) |
| STOCK-19 | P1 | CSV import invalid rows previewed and skipped | 1) CSV containing: empty name; negative price; fractional quantity `1.5`; target ≤ threshold; duplicate SKU within file; SKU over 64 chars 2) Open import preview in Add new mode | Each bad row listed under problems with its specific error (name required, cannot be negative, must be whole number, target must exceed threshold, duplicate SKU in file, SKU too long); valid rows still importable; Import button disabled when zero valid rows |
| STOCK-20 | P1 | CSV import Add-new conflict | 1) CSV row reusing P1's SKU 2) Preview in Add new, then switch to Update existing | In Add new: row is a problem ("already exists — switch to Update existing"). In Update existing: row previews as update |
| STOCK-21 | P2 | CSV import header and file errors | Try: (a) file missing `name` column (b) duplicate header column (c) empty file (d) headers only, no rows (e) non-UTF-8 binary file renamed `.csv` (f) cancel the file picker | (a) "Missing required column: name." (b) "Duplicate column: …" (c) "The file is empty." (d) "No product rows found in that file." (e) "That file is not a readable CSV (UTF-8)." (f) nothing happens, no import dialog |
| STOCK-22 | P2 | CSV aliases, quoting, BOM | 1) CSV using alias headers (`id,cost,price,qty,threshold,target`) with a quoted name containing a comma and a UTF-8 BOM | Imports correctly; comma-containing name preserved as one field |
| STOCK-23 | P1 | Import is owner-only in UI | 1) As attendant, open Stock (Restock list) and look for import | No Import menu item, no Add product (attendant sees read-only list per ROLE-05) |

## 8. Restocks and purchase orders (RESTOCK / PO)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| RESTOCK-01 | P0 | Restock happy path with preview | 1) Stock row P2 → Restock 2) Quantity 26, buying price 70 3) Observe preview, Save | Preview shows `4 → 30 units`, restock cost 1,820, new weighted-average cost ≈ 69 ((60×4 + 70×26)/30); after save: qty 30, buying price becomes the weighted average, "Restock saved." message, P2 leaves Low stock |
| RESTOCK-02 | P1 | Restock validation | Try quantity 0, empty quantity, empty price | Save button disabled until quantity > 0 and price present; price 0 is allowed (free stock) and weighted average recomputes accordingly |
| RESTOCK-03 | P1 | Restock history | 1) Stock menu → Restock history | Lists restocks newest first with product, quantity, actor role, date, total cost; empty shop shows "No restocks yet" |
| RESTOCK-04 | P0 | Restock spend in Summary | 1) Restock (RESTOCK-01) 2) Summary Today → Financial details | Stock purchases increases by 1,820 for today; other periods unaffected |
| RESTOCK-05 | P1 | Attendant restock entry point (verify current behaviour) | 1) As attendant, inspect dashboard, Restock list, and POS for any restock action 2) Lab: record a restock from a second owner-role device and sync | Current UI exposes **no** attendant restock form (attendant stock view is read-only); record this as a finding if the product requirement (README two-phone drill) expects attendants to restock. Store-level: a synced `restockCreated` event applies exactly once on the peer (quantity and weighted cost update, no double-count on re-sync, SYNC-04) |
| PO-01 | P0 | Create purchase order from Restock checklist | 1) Shop tools → Restock checklist 2) Note suggested quantities (gap to target after on-hand and incoming orders) 3) Enter supplier "Acme Ltd", set expected date +7 days 4) Create purchase order | Orders created for selected low products at current buying prices; **on-hand stock does not change**; Orders badge on Stock screen increments; closing checklist shows the order as recorded |
| PO-02 | P1 | Checklist suggestions account for incoming orders | 1) Create a PO for P2 (PO-01) 2) Reopen Restock checklist | P2 suggested quantity reduced by the outstanding amount; if on-hand + incoming now exceeds the low threshold, P2 drops off the checklist |
| PO-03 | P1 | Checklist validation | 1) Clear supplier 2) Set a quantity to 0 3) Deselect all products | "Enter a supplier and positive order quantities."; nothing created. Empty checklist shows "No products need restocking." with no create bar |
| PO-04 | P0 | Receive purchase order in full | 1) Stock → Orders 2) Receive the PO-01 order at full outstanding qty, actual price = ordered price 3) Confirm | Stock increases by received qty at weighted-average cost; order shows "Complete"; a restock row linked to the order appears in Restock history |
| PO-05 | P0 | Partial receipt | 1) Receive part of an order (e.g. 10 of 26) 2) Receive the remainder later | After part 1: order still open showing `10/26 received`; stock +10 only. After part 2: order Complete; stock +26 total, no double count |
| PO-06 | P0 | Over-receipt rejected | 1) Receive dialog: quantity greater than outstanding, quantity 0, empty price | "Enter a valid quantity and unit cost."; order and stock unchanged |
| PO-07 | P1 | Receipt at different actual price | 1) Receive at a higher actual buying price than ordered | Weighted-average cost blends the actual price; order's expected price does not override reality |
| PO-08 | P1 | Cancel purchase order | 1) Orders → Cancel on an open order 2) Confirm dialog ("Cancel the remaining N units from supplier?") 3) Repeat and tap Keep order on another order | Confirmed: order shows Cancelled, outstanding no longer counts as incoming, further Receive/Cancel impossible. Keep order: order untouched |
| PO-09 | P1 | Expected date rules | 1) Checklist: try to pick a past expected date 2) Receive/cancel a completed order via UI | Date picker minimum is today; completed/cancelled orders show Complete/Cancelled with no actions |
| PO-10 | P2 | Orders list empty and due dates | 1) Fresh shop → Orders 2) Order with expected date | "No purchase orders yet."; orders with dates show "due <date>" in the subtitle |

## 9. Stock adjustments, movements, and counts (ADJ)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| ADJ-01 | P0 | Adjust stock with reason | 1) Stock row → Adjust stock 2) Set actual quantity below current (damage) 3) Reason = Damaged 4) Save | Dialog preview shows `Current X → Y (−N)` while typing; after save quantity = Y; a negative adjustment movement with reason Damaged appears; Summary stock figures unaffected (adjustments are not expenses) |
| ADJ-02 | P1 | Adjustment reasons incl. Other free text | 1) Adjust with reason Other and empty note 2) Save 3) With note "Water damage" | Empty note: "Enter a quantity and reason." Other + text: saved with that exact reason in movements |
| ADJ-03 | P1 | Adjustment validation | 1) Empty/non-numeric quantity 2) Save with unchanged quantity | Empty: blocked with message. Unchanged quantity: saves with **no** adjustment movement recorded (zero delta is not journaled) |
| ADJ-04 | P0 | Stale adjustment race | 1) Open Adjust for P1 (qty shown 22) 2) On another device (or via sync) sell 1 × P1 so qty becomes 21 3) Save adjustment on first device | "Stock changed. Reopen the adjustment and retry."; stock stays 21; reopening shows the new quantity |
| ADJ-05 | P1 | Stock movements ledger contents | 1) Stock menu → Stock movements | All movement types listed newest first with signed delta, detail, date, actor role, and running balance where an opening balance exists: Sale (−), Sale void (+), Customer return (+, restocked only), Restock (+), adjustments with recorded reason |
| ADJ-06 | P1 | Movements filters and search | 1) Chip-filter Sales / Restocks / Adjustments / Voids / Returns 2) Search a product name 3) Search nonsense | Only matching type+name shown; no-match shows "No matching movements"; deltas colour-coded green/red by sign |
| ADJ-07 | P0 | Stock count happy path | 1) Shop tools → Stock count 2) Select P1 and P4, counted quantities equal to expected for P1, 2 less for P4 3) Save | Quantities updated (P4 −2); count recorded under Past counts with lines Expected · counted · difference and actor role; variance adjustments with reason "Physical count" in movements |
| ADJ-08 | P0 | Stock count validation | 1) Save with nothing selected 2) Enter a negative-parse value (blank) for a selected product | "Select products to count." / quantities must parse to ≥ 0; nothing changes on failure |
| ADJ-09 | P1 | Sync before counting | 1) Attendant sells items offline 2) Owner opens Stock count and taps Sync (card shows last-synced state) 3) Observe expected quantities | Remote sales pulled first ("Stock synced with cloud." or a connection message offline); expected quantities reflect the synced stock before counting |
| ADJ-10 | P1 | Count race protection | 1) Open Stock count, select P1 2) Change P1 stock elsewhere (sale/restock on synced device) 3) Save count | "Stock changed. Reopen the count and check quantities."; no partial application |
| ADJ-11 | P1 | Count with zero differences | 1) Count P1 with counted = expected 2) Save | Count record stored with zero differences; no adjustment movements created; quantities unchanged |
| ADJ-12 | P0 | Count reconciles a conflict product | 1) Produce a ledger conflict (SYNC-14) 2) POS shows product blocked 3) Record a stock count setting the true physical quantity 4) Open POS | Conflict warning clears; product sellable again at the counted quantity; ledger balance no longer negative |

## 10. POS browsing and cart (POS)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| POS-01 | P0 | Open POS from Summary and from Sales | 1) Summary → Open POS 2) Back, Sales → New sale | POS grid opens both ways; Summary remains the highlighted nav tab while POS is open |
| POS-02 | P0 | Tap-to-add and basket total | 1) Tap P1 twice, P4 once | Tiles show ×2 / ×1 badges; footer shows "3 items in basket" and total 2×900 + 550 = 2,350 |
| POS-03 | P0 | Add capped at available stock | 1) Tap P2 (qty 4) five times | 5th tap blocked: "All available stock is already in the basket."; tile reads "All in basket"; badge ×4 |
| POS-04 | P1 | Search by name | 1) Type `milk`, `MILK`, `suk` | Case-insensitive substring matches; clear (×) button appears and resets |
| POS-05 | P0 | Scanner-style exact code entry | 1) Type full SKU `SUG-1KG` and submit (Enter) 2) Repeat with full barcode `6001001` | Product added to basket immediately and search cleared each time (simulates barcode scanner) |
| POS-06 | P1 | Exact code, out of stock | 1) Submit exact SKU of P3 (qty 0) | "Phone Charger is out of stock."; basket unchanged |
| POS-07 | P1 | Exact code matches multiple products | 1) Lab data with two products sharing a code path (or duplicate-code import batch prevented by STOCK rules; use synced/seeded anomalies) 2) Submit the shared code | "This code matches more than one product."; nothing added |
| POS-08 | P1 | Category chips | 1) Tap Grocery, Dairy, Accessories, All in turn | Grid filters by product category; chips row includes All and Top sellers plus each distinct category present, sorted |
| POS-09 | P1 | Top sellers chip | 1) After baseline sales, tap "Top sellers" | Shows up to the 8 products with most net units sold in the last 30 days (voids excluded, returns deducted); products never sold are absent |
| POS-10 | P1 | Out-of-stock visibility toggle | 1) Note P3 hidden by default 2) Enable "Out of stock (1)" chip 3) Disable | P3 appears greyed as "Out of stock" and cannot be added; count in chip label matches zero-qty products; disabling hides them again |
| POS-11 | P1 | Empty results messaging | 1) Search a nonsense term with out-of-stock hidden vs shown | "No in-stock products match" (hidden mode) vs "No matching products" (shown mode) |
| POS-12 | P1 | Low-stock tile labelling | 1) View P2 tile as owner, then as attendant | Owner: "4 · Low stock" (available count shown). Attendant: "Low stock" with no number. Healthy tile: owner "N available", attendant "Available" |
| POS-13 | P0 | Direct quantity entry in checkout | 1) Add P1, open checkout 2) Tap the quantity, set 5, Update 3) Set 0, set a value above stock (30) | 5 accepted and totals recompute; 0 removes the line; above-stock shows "Quantity exceeds available stock." and keeps prior qty |
| POS-14 | P1 | Stepper add/remove in checkout | 1) In checkout, tap + and − per line | + stops at available stock; − to zero removes the line; removing the last line closes checkout and returns to POS with empty basket |
| POS-15 | P1 | Closing checkout preserves cart | 1) Add items, open checkout, close with × | POS basket still holds the items (cart survives closing the sheet); reopening checkout shows the same quantities |
| POS-16 | P2 | Responsive grid columns | 1) Resize/rotate across phone portrait, landscape, tablet widths | 2 columns under 520dp, 3 from 520dp, 4 from 800dp, 5 from 1050dp; tiles remain tappable; no overflow |
| POS-17 | P1 | Conflict product blocked in POS | 1) With a ledger-conflict product (STOCK-16) tap its tile | "Reconcile this product's stock before selling."; tile shows "Reconcile stock" |

## 11. Checkout, payments, discounts, receipt (PAY)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| PAY-01 | P0 | Cash sale, exact amount (blank received) | 1) Basket 1 × Sukari 2) Checkout, Cash selected, leave Cash received blank 3) Record sale | Sale recorded; receipt shows cash received 900 and change 0; stock −1; sale in Sales history as Cash |
| PAY-02 | P0 | Cash sale with tender and change | 1) Basket total 900 2) Cash received 1000 | Live preview "Change due · KSh 100"; receipt/history show Cash received 1,000, Change 100; total still 900 |
| PAY-03 | P0 | Cash underpayment blocked | 1) Cash received 500 on a 900 total | Preview "Short by · KSh 400"; Record fails: "Cash received must cover the sale total."; no sale, stock unchanged |
| PAY-04 | P1 | Cash received non-numeric | 1) Type letters/spaces/`12.5` into Cash received (digits-only field) | Letters and decimal point cannot be entered; empty means exact amount; recorded cashReceived is a whole-KSh integer |
| PAY-05 | P0 | M-Pesa sale happy path | 1) Basket 1 × Phone Cover 2) Payment M-Pesa 3) Reference `QK999ZZ11`, tick "I confirmed the payment was received" 4) Record | Sale recorded with reference saved; receipt shows M-Pesa reference; Summary M-Pesa increases by 550 |
| PAY-06 | P0 | M-Pesa without reference blocked | 1) M-Pesa, confirmation ticked, reference blank 2) Record | "Enter the M-Pesa transaction reference."; no sale recorded. Reference over 64 chars is also rejected |
| PAY-07 | P0 | M-Pesa without confirmation blocked | 1) M-Pesa, reference entered, confirmation unticked 2) Record | "Confirm that the M-Pesa payment has been received."; no sale recorded |
| PAY-08 | P1 | Switching payment method clears stale requirements | 1) Enter M-Pesa reference, switch to Cash, record | Cash path used (blank = exact); the M-Pesa reference is not saved on a cash sale |
| PAY-09 | P0 | Owner discount within limits, no reason needed ≤10% | 1) Owner checkout, subtotal 1,000 (lab quantities) 2) Discount 100 (exactly 10%) 3) Record, no reason | Total 900; discount allocated across lines; receipt shows Discount −100; boundary: exactly 10% does **not** require a reason |
| PAY-10 | P0 | Discount above 10% requires reason | 1) Discount 150 on subtotal 1,000 (15%) 2) Try recording with blank reason 3) Add reason "Loyal customer" (≤120 chars) 4) Record | Blank reason blocked: reason required above 10%. With reason: sale records; reason stored and shown on receipt and sale details |
| PAY-11 | P0 | Discount cap 25% | 1) Discount 260 on subtotal 1,000; then exactly 250 | 260 rejected ("cannot exceed 25% of the subtotal" / exceeds subtotal rules); 250 accepted |
| PAY-12 | P0 | Discount invalid amounts | 1) Discount greater than subtotal 2) Discount text `abc` (digits field blocks letters; lab/store entry bypassing the field) 3) Reason longer than 120 chars (UI caps entry at 120; lab/store entry) | Whole-KSh errors: "Enter the discount as a whole KSh amount." / "Discount cannot exceed the sale subtotal." / "Discount reason must be 120 characters or fewer."; no sale recorded in any case |
| PAY-13 | P0 | Attendant discount attempt (store-level) | 1) As attendant there is no discount field 2) Lab/API-level: attempt recordSale with discountAmount > 0 as attendant | Rejected: "Only the owner can apply a discount." UI verification is absence of the field (ROLE-07) |
| PAY-14 | P0 | Price-change race in checkout | 1) Add P4 at 550, open checkout 2) On ENV-B/owner-second-device change P4 selling price to 600 and sync, or edit price in lab 3) Tap Record sale on first device | First tap does **not** record: warning "A product price changed. Review the updated total, then record again." with the new 600 total; second tap records at 600. Sale stores price-at-sale 600 |
| PAY-15 | P0 | Insufficient stock at record time | 1) Basket with qty = available 2) Sell the same stock from the other device and sync 3) Record on first device | Rejected with not-enough-stock error; **atomic**: no partial sale, no stock change on first device for any line |
| PAY-16 | P0 | Sale price/operator snapshots immutable | 1) Record sale at price X by attendant 2) Change product price and rename product 3) Open the old sale in Sales history and re-export CSV | Old sale still shows original prices, product name at sale, operator name/id, cash/reference data unchanged; profit uses snapshot buying price |
| PAY-17 | P0 | Empty-basket checkout impossible | 1) POS with empty basket 2) Remove all lines in checkout | Checkout button disabled when basket empty; checkout auto-closes when cart empties; store rejects empty sale "Add a product first." |
| PAY-18 | P1 | Local save failure and retry without duplication | 1) Lab: make local flush fail once (storage full simulation) 2) Record sale 3) Restore storage, tap Retry save | First attempt: "Could not save locally. Check storage and retry." with Retry save affordance; retry saves **once** (single sale in history, stock decremented once) |
| PAY-19 | P0 | Double-tap Record guarded | 1) Tap Record sale twice rapidly | Busy state ("Saving…") blocks the second tap; exactly one sale exists afterwards |
| PAY-20 | P1 | Receipt contents (cash) | 1) Complete PAY-02 2) Read receipt sheet | Sale reference (8-char compact ID), date/time, each line qty × price = line total, Subtotal, Discount line if any, TOTAL, Payment · Cash, Cash received, Change, discount reason if any, "Served by · <operator>", thank-you line |
| PAY-21 | P1 | Receipt contents (M-Pesa + discount) | 1) Complete PAY-05 with a discount 2) Read receipt | Shows M-Pesa reference, Discount −amount, discount reason, correct total = subtotal − discount |
| PAY-22 | P1 | Copy receipt to share | 1) On receipt tap "Copy receipt to share" 2) Paste into a notes app | Message "Receipt copied. Paste it into a message to share."; pasted text matches the receipt (reference, lines, totals, payment details, served-by) |

## 12. Sales history, voids, and returns (SALES)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| SALES-01 | P0 | History lists baseline sales newest first | 1) Sales tab, period All time | S2 above S1 with date/time, reference, item count, operator, payment/status pill, total; KPI card shows net sales and counts of sales/returns/voids |
| SALES-02 | P0 | Period filters (day/week/month/year) | 1) Switch period chip through Today, This week, This month, This year | Only sales in the chosen window; period label correct (day date, Mon–Sun week span, month year, plain year); prev/next chevrons step one period |
| SALES-03 | P1 | Period navigation bounds | 1) On Today, try Next 2) Step Previous repeatedly towards year 2000 territory in lab data | Next disabled beyond the current period; Previous disabled before 2000-01-01; All time and Custom show no prev/next chevrons |
| SALES-04 | P1 | Custom range picker | 1) Choose Custom range 2) Pick a 3-day range covering S1 only 3) Pick a single day | Range applies inclusively (end day included); label shows start–end; future dates not selectable (picker caps at today) |
| SALES-05 | P1 | Date picker per period | 1) On This month tap the period label, pick last month | Anchor moves; label and list show that month; Next chevron returns towards current month |
| SALES-06 | P0 | Search by product, reference, sale ID | 1) Search `sukari` 2) Search S1's reference 3) Search a fragment of a sale ID 4) Clear | Matching sales (and returns whose items/reason match) shown; clear restores; search resets paging to page 1 |
| SALES-07 | P0 | Payment filter | 1) Filter → Payment = Cash, Apply 2) M-Pesa 3) All payments | Only that payment method's sales; returns filter by **refund** method; KPI net recomputes for the filtered set |
| SALES-08 | P0 | Status filter | 1) Filter → Status = Completed, then Voided, then Returns 2) Combine with a payment filter | Completed excludes voided; Voided shows only voided; Returns shows only return entries (negative totals); combined filters intersect |
| SALES-09 | P1 | Clear filters and empty states | 1) Apply an impossible search 2) Use "Clear payment/status" in filter sheet, and "Clear filters and date range" on the empty state | Empty state distinguishes filtered ("No transactions match these filters.") from empty period ("No transactions in this period."); clearing restores All time with no filters |
| SALES-10 | P0 | Void a sale (owner) happy path | 1) Open S1 → Void sale 2) Enter reason "Wrong item rung" 3) Confirm | Message "Sale voided and stock restored."; Sukari qty back +2; sale shows Voided pill and void reason in details; Summary/Sales KPI exclude it; a positive Sale void movement appears |
| SALES-11 | P0 | Void requires a reason | 1) Open a sale → Void sale 2) Leave reason blank | Confirm button disabled until non-blank reason (max 200 chars); Cancel leaves the sale untouched |
| SALES-12 | P1 | Cannot void twice, cannot void returned sale | 1) Reopen the SALES-10 voided sale 2) Record a return on another sale, reopen it | Voided sale shows no Void action. Returned sale shows **no Void button** (returns and voids are mutually exclusive); store also rejects with "A returned sale cannot be voided." |
| SALES-13 | P1 | Sale details sheet fields | 1) Open an M-Pesa discounted sale's details | Date/time, payment or Voided, role, reference, attendant/operator name, payment reference, cash received/change due, discount reason, per-line qty × price-at-sale and totals, subtotal/discount/total, sale ID, void reason if voided |
| SALES-14 | P0 | Partial return, restocked | 1) Open S1 (2 × Sukari @900) → Record return 2) Return qty 1, keep "Return to stock" ticked 3) Refund method Cash (default = original payment) 4) Reason "Customer changed mind" 5) Save | "Return recorded."; Sukari +1 back in stock; history gains a Return row −900; net sales and Summary cash drop by 900; return details show qty returned · restocked, reason, processed by, refund total |
| SALES-15 | P0 | Return **not** restocked (damaged) | 1) Return 1 × Phone Cover with "Return to stock" unticked, reason "Cracked cover" 2) Save | Refund still recorded and net sales drop, but Phone Cover stock does **not** increase; movement ledger shows no return movement for that line; details show "not restocked" |
| SALES-16 | P1 | Per-item restock choice in one return | 1) Sale with 2 different products; return both, restock only one 2) Save | Only the ticked product's stock increases; the other line refunds without restocking |
| SALES-17 | P0 | Return quantity limits | 1) Try to return more than sold (stepper max = sold − already returned) 2) Return 1, save, reopen return and try to return the remainder + 1 | Stepper caps at remaining returnable qty; cumulative returns cannot exceed sold qty ("Return quantity exceeds the amount sold." at store level); fully-returned lines disappear from the dialog |
| SALES-18 | P0 | Return validation | 1) Open Record return, set qty 0 everywhere 2) Set qty 1 but leave reason blank 3) Enter a 201-char reason | Save disabled while qty empty or reason blank; reason capped at 200 chars in UI; store rejects blank/over-long reasons |
| SALES-19 | P0 | Return refund uses original prices incl. discount share | 1) Sell 2 × item @500 with 100 total discount (PAY-09 style) 2) Return 1 3) Check refund amount | Refund = 500 − 50 discount share = 450 (pro-rata discounted price), not the current catalog price even if the price changed since the sale |
| SALES-20 | P1 | Voided sale cannot be returned | 1) Void a sale 2) Open its details | No Record return action available (voided sales are not returnable; store: "A voided sale cannot be returned.") |
| SALES-21 | P1 | Refund method independent of original payment | 1) Return a cash sale with refund method M-Pesa 2) Check Summary cash/M-Pesa and Daily closing expected amounts | Cash totals unchanged by this return; M-Pesa net drops by the refund; closing expected M-Pesa for the return day reflects it (DAILY-02) |
| SALES-22 | P1 | Pagination of history | 1) Lab/demo data with > 15 transactions 2) Page through | 15 per page; "start–end of total transactions"; prev/next enable/disable correctly; paging jumps scroll to top; filters/search reset to page 1 |
| SALES-23 | P1 | Second partial return on same sale | 1) Return 1 of 2 units (SALES-14) 2) Return the last unit with a different reason/method | Both returns listed separately; available-to-return reaches 0; third attempt impossible in UI |

## 13. Expenses (EXP)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| EXP-01 | P0 | Record expense happy path | 1) Summary → Expenses → Record expense 2) Category Rent, description "February rent top-up", amount 350, today 3) Save | Expense listed with description, amount, category · date; store validates category/description/positive amount/valid date |
| EXP-02 | P1 | Expense categories | 1) Open the category dropdown | Exactly: Transport, Rent, Supplies, Wages, Other (default Rent) |
| EXP-03 | P0 | Expense validation | Try: (a) empty description (b) amount 0 (c) amount blank/non-numeric | "Enter a description and positive amount."; nothing saved |
| EXP-04 | P1 | Backdated expense counts in its own period only | 1) Note Summary→Financial details expenses for Today 2) Record an expense dated yesterday 3) Recheck Today, then record one dated today | Yesterday's expense does not change today's figures (period windows are by expense date); today's expense increases today's Shop expenses by its amount. Date picker allows 2000-01-01..today, never future |
| EXP-05 | P0 | Void expense | 1) Expenses list → Void on EXP-01 2) Confirm dialog 3) Cancel path on a second expense | Confirmed: row shows "Voided", Void button disappears, Summary expenses/profit restore. Cancel: expense untouched. Dialog text: excluded from profit totals |
| EXP-06 | P1 | Expense save failure retry | 1) Lab flush failure on save 2) Retry save | "Could not save locally. Please retry." then Retry save succeeds once (no duplicate expense) |
| EXP-07 | P1 | Expenses list ordering and empty state | 1) Fresh shop → Expenses 2) Add expenses on different dates | "No expenses recorded" when empty; otherwise newest date first |
| EXP-08 | P0 | Attendant sees no expenses | 1) Attendant Summary and menus | No Expenses action anywhere; attendant dashboard unchanged (ROLE-04) |

## 14. Daily tools: closing and performance (DAILY)

(Attendant accounts, restock checklist, stock count, and backup live in Shop tools; checklist is covered in PO-01..03, counts in ADJ-07..12, backup in §16.)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| DAILY-01 | P0 | Daily closing matches expected | 1) Shop tools → Daily closing (today) 2) Read expected Cash/M-Pesa 3) Enter actuals equal to expected 4) Save | Expected = non-voided sales today per payment method minus today's returns per refund method (SALES-21); differences show 0; closing saved and appears in Closing history with cash/M-Pesa differences |
| DAILY-02 | P0 | Closing variance preview | 1) Enter actual cash 200 below expected | Live "Difference −KSh 200" under the field updates as you type; saving records the shortfall, no blocking |
| DAILY-03 | P0 | Closing validation | 1) Leave one amount blank 2) Enter negative | "Enter both totals, using 0 where needed."; blank blocked. Zero for both is valid when expected is zero |
| DAILY-04 | P1 | Re-close same day overwrites | 1) Save a closing for today 2) Reopen Daily closing today 3) Change actuals, save again | Existing actuals prefilled on open; second save updates the same day's record (history shows one entry for the day with new differences), never a duplicate day |
| DAILY-05 | P1 | Backdated closing and picker bounds | 1) Pick a past date with sales 2) Try to pick a future date | Past day shows that day's expected amounts and any existing closing; picker max is today (store rejects future days) |
| DAILY-06 | P1 | Closing excludes voided sales and opening float | 1) Void one of today's sales 2) Reopen closing | Expected drops by the voided total; helper text confirms expected excludes opening cash float |
| DAILY-07 | P1 | Product performance windows | 1) Shop tools → Product performance 2) Toggle Last 7 days / Last 30 days | Most sold (top 5 by net units, only > 0) and Least sold (bottom 5) recompute per window; units and revenue are net of returns and exclude voids |
| DAILY-08 | P2 | Performance empty states | 1) Fresh shop → Product performance | "No products yet." with no products; with products but no sales in window: "No sales in this period." in Most sold, least-sold lists zero-sale products alphabetically-tied |
| DAILY-09 | P1 | Performance tie-breaking | 1) Lab data with equal units on two products | Ties broken by product name A–Z in both lists |

## 15. Shop tools hub and attendant accounts (TOOLS)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| TOOLS-01 | P1 | Shop tools hub contents | 1) Owner menu → Shop tools | Tiles: Attendant accounts (signed-in owner with API only), Restock checklist, Stock count, Daily closing, Product performance, Backup and restore; each opens its page; back returns to hub |
| TOOLS-02 | P1 | Attendant never sees Shop tools | 1) Attendant top-bar menu | Only Account item; no route to Shop tools pages (ROLE-03) |
| TOOLS-03 | P0 | Create attendant happy path | 1) Shop tools → Attendant accounts 2) Name, email, temporary password ≥ 8 chars 3) Create attendant | "Attendant account created for <email>."; attendant appears under "Attendants in this shop"; attendant can immediately sign in with those credentials (AUTH-07) |
| TOOLS-04 | P0 | Create attendant validation | Try: (a) blank name (b) email without `@` (c) password 7 chars (d) duplicate email | (a/b) "Enter the attendant's name and a valid email." (c) temporary-password-at-least-8 message (d) "That email already has an account." |
| TOOLS-05 | P1 | Attendant list refresh and empty state | 1) Fresh shop → Attendant accounts 2) Create one, reopen screen | Empty: "No attendant accounts yet." After creation: list shows display name and email, refreshed from server |
| TOOLS-06 | P1 | Attendant accounts offline | 1) Airplane mode → Attendant accounts → create | "Could not reach Neon. Check your connection."; no half-created local-only account |
| TOOLS-07 | P2 | Owner-only enforced server-side | 1) Lab/API: call create/list attendants with an attendant JWT (ENV-G) | 403 `owner_only` with friendly message if surfaced; no attendant created (see API-05) |

## 16. Backup, restore, and exports (BACKUP)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| BACKUP-01 | P1 | Protection status tiles initial state | 1) Fresh shop → Shop tools → Backup and restore | "This phone": "No phone backup yet…" warning icon. "Cloud backup": "Not signed in — sign in to enable" when signed out, else Never/last time. "Your own file": "No export yet…" |
| BACKUP-02 | P0 | Manual phone backup | 1) Tap "Back up now (this phone)" | "Backup saved on this phone."; tile updates to the current timestamp; entry appears under Phone backups with reason `manual` and correct product/sale counts |
| BACKUP-03 | P0 | Restore phone backup | 1) Make a change (record a sale) 2) Restore the BACKUP-02 backup, confirm dialog (shows time, reason, counts) | "Shop records restored."; the test sale is gone and stock matches the backup point; a `pre-restore` backup of the pre-restore state was taken first (undo path exists); Cancel on the dialog changes nothing |
| BACKUP-04 | P1 | Daily automatic phone backup | 1) Lab: set device date forward a day (or clear today's backups on emulator) 2) Relaunch app 3) Open Backup screen | A backup with reason `daily` exists for the new day without any manual tap |
| BACKUP-05 | P1 | Pre-upgrade backup | 1) Lab: open an older-format database with the new build | A `pre-upgrade` local backup is created and the upgraded snapshot written; no records lost |
| BACKUP-06 | P0 | Cloud backup now | 1) Online, signed in 2) Tap "Back up to cloud now" | "Cloud backup is up to date."; Cloud tile timestamp updates; a new entry appears under Cloud backups (grouped by month, newest first) with generation and counts |
| BACKUP-07 | P0 | Cloud backup offline | 1) Airplane mode → "Back up to cloud now" | Message that cloud backup is waiting/unavailable; **local data and sales unaffected**; tile keeps the old timestamp with a warning state; succeeds after reconnect (manual retry) |
| BACKUP-08 | P0 | Restore cloud backup (this device) | 1) Record changes after BACKUP-06 2) Cloud backups → Restore on the BACKUP-06 version, confirm | "Shop records restored from cloud."; records match that version; a safety phone backup of the pre-restore state exists. Cancel leaves everything unchanged |
| BACKUP-09 | P0 | Cloud restore propagates to other devices | 1) Owner restores an older cloud version on ENV-A 2) ENV-B syncs | ENV-B adopts the restored records wholesale at next sync (after its own safety backup) instead of resurrecting newer records via merge; retired records do not come back on either device |
| BACKUP-10 | P1 | Cloud list failure and emptiness | 1) Open Backup screen offline with sync configured 2) Fresh shop with no cloud backup, online | Offline: "Could not load cloud backups. Check your connection and reopen this screen." plus phone backups still listed. Empty online: "No cloud backups yet. Tap Back up to cloud now." |
| BACKUP-11 | P2 | Cloud list cap note | 1) Lab shop with over 200 cloud versions | List shows newest 200 and the note "Showing the newest 200 cloud backups." |
| BACKUP-12 | P0 | Export backup file (unprotected) | 1) Export backup file 2) Passphrase dialog: leave blank → Continue 3) Save as `dukenyi-live-<date>.json` 4) Open file in text editor (ENV-F) | File picker suggests `dukenyi-live-YYYY-MM-DD.json`; "Backup saved."; "Your own file" tile timestamp updates; JSON is a checksummed v2 backup containing products, sales, returns, restocks, POs, expenses, adjustments, closings, counts |
| BACKUP-13 | P0 | Export backup file (passphrase-protected) | 1) Export with a passphrase set 2) Confirm the saved file | File is AES-encrypted (not readable JSON); cancelling the passphrase dialog aborts the export entirely (no file, no tile update) |
| BACKUP-14 | P0 | Restore from unprotected file | 1) Make a damaging change 2) Restore from backup file → pick BACKUP-12 file 3) Confirm dialog shows product/sale counts and taken-at time | "Shop records restored."; data matches the file; a pre-restore phone backup was created first; Cancel at confirm changes nothing |
| BACKUP-15 | P0 | Restore encrypted file: wrong then correct passphrase | 1) Pick BACKUP-13 file 2) Enter wrong passphrase 3) Retry with correct passphrase | Wrong: passphrase/damaged-backup error, data unchanged, no partial restore. Correct: restore proceeds as BACKUP-14 |
| BACKUP-16 | P0 | Restore invalid files rejected safely | Try each file and confirm data unchanged afterwards: (a) a random `.json` text file (b) a Dukenyi backup with one character flipped (tampered) (c) an unsupported future version (d) a truncated backup | (a) "This is not a readable Dukenyi backup." (b) integrity/decoding failure message (c) "Unsupported shop backup version." (d) could-not-read error; in all cases current records intact and no replace-confirm is reached with bad data |
| BACKUP-17 | P1 | Restore warnings: different shop / demo-vs-live / legacy | 1) Restore a backup exported from shop-2 into shop-1 2) Restore a demo backup into live data 3) Restore a legacy v1 file (lab fixture) | Confirm dialog warns respectively: belongs to a different shop; is a demo/live backup while using the other kind; legacy format has no expense records (expenses from that era cannot come back from the file). Proceeding still works after acknowledging |
| BACKUP-18 | P0 | Export all shop data (ZIP) | 1) Export all shop data (ZIP), blank passphrase 2) Unzip with ENV-F 3) Inventory contents | `dukenyi-live-all-data-<date>.zip` containing the full JSON backup plus CSV ledgers for products, sales, returns, restocks, purchase orders, expenses, adjustments, closings, and stock counts; spot-checks match on-screen totals; "Complete data archive saved." |
| BACKUP-19 | P1 | Export sales CSV | 1) Export sales spreadsheet (CSV) 2) Open in a spreadsheet viewer | `dukenyi-live-sales-<date>.csv` with columns date, sale_id, operator, payment method/reference, status/void fields, per-line product/qty/prices/discounts, cash received/change; P5's comma-containing name is correctly quoted/escaped; "Sales spreadsheet saved." |
| BACKUP-20 | P1 | Export expenses CSV | 1) Export expenses spreadsheet (CSV) 2) Open and compare with Expenses screen | `dukenyi-live-expenses-<date>.csv` rows match recorded expenses incl. voided flags; cancelling the save picker shows no success message |
| BACKUP-21 | P1 | Export-freshness warning | 1) Lab: set last-export older than 30 days (or never exported) 2) Open Backup screen | "Your own file" tile warns (amber) and for stale exports says "export again this month"; fresh export (< 30 days) shows plain check |
| BACKUP-22 | P1 | Signed-out backup screen limits | 1) Signed-out preview build → Shop tools path as available (owner preview) | Cloud actions unavailable with "Not signed in — sign in to enable"; phone backup and file export still work on local data |
| BACKUP-23 | P2 | Retention pruning (operator, lab) | 1) Lab: seed backups/versions across days, weeks, months, years 2) Trigger pruning (new backup / snapshot push) | Grandfather-father-son keeps: newest 3 always, everything from last 7 days, newest per week for 12 weeks, newest per month for 36 months, newest per year, plus newest per generation; oldest redundant copies removed; pruning failure never fails the backup itself |

## 17. Offline-first sync and multi-device (SYNC)

General rules under test: the local store is always the working copy; sales confirm only after local save; every mutation journals an event; remote events apply idempotently; snapshots bootstrap fresh devices and carry owner-published replacements.

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| SYNC-01 | P0 | Offline sale then reconnect (single device) | 1) Airplane mode: record a cash sale 2) Verify it in Sales/Stock offline 3) Reconnect, reopen app | Sale visible offline immediately with stock decremented; after reconnect the pending change pushes (debounced a few seconds after changes) and cloud timestamp advances; no duplicate sale |
| SYNC-02 | P0 | POS sync-warning rules | 1) Online: record a sale, open POS immediately 2) Lab: force sync error, open POS 3) Lab: set last-sync > 24 h ago, open POS | (1) **No** warning for merely-pending debounced sync. (2) Error warning with pending count, server message, "avoid selling the same stock offline on another device", and a Sync now action. (3) Stale (> 24 h) warning shows last-sync date; sales still allowed on this device |
| SYNC-03 | P0 | Two-phone offline convergence (core drill) | 1) ENV-A owner and ENV-B attendant both online until synced, then airplane mode on both 2) Attendant: record a sale 3) Owner: record a different sale, record a restock, and void an existing sale 4) Reconnect both, open apps, wait for backed-up state | Both devices converge: each shows **both** new sales and the restock, stock quantities identical and correct on both, voided sale voided on both, no duplicates. (The README drill also asks the attendant to restock; see RESTOCK-05 — the current attendant UI has no restock entry point, so restock is exercised on the owner device here) |
| SYNC-04 | P0 | Idempotent re-application | 1) Sync a sale ENV-B → ENV-A 2) Force repeated syncs / kill and reopen ENV-A mid-sync, sync again | Stock decremented exactly once per sale on every device; re-delivered events are no-ops; counts stay stable across sync cycles |
| SYNC-05 | P0 | Fresh device bootstrap via snapshot | 1) Uninstall/reinstall on ENV-C (or clear data) 2) Sign in as attendant 3) Wait for initial sync | Shop appears (snapshot baseline + event catch-up); attendant sees same products/sales; then records a sale that flows back to ENV-A |
| SYNC-06 | P0 | Pending events survive restart | 1) Airplane mode: sale + expense + restock 2) Kill app 3) Relaunch still offline 4) Reconnect | All three changes pending and intact after restart (journal persisted); after reconnect all three sync exactly once |
| SYNC-07 | P0 | Kill app right after a sale | 1) Record sale, immediately force-stop before debounce fires 2) Relaunch online | Sale present locally (flushed) and syncs after relaunch; exactly one copy everywhere |
| SYNC-08 | P1 | App pause/resume sync behaviour | 1) Record a sale 2) Background the app (pause), wait, foreground it (resume) | Pause triggers a prompt push attempt (snapshot pushes throttled to ~6 h for automatic pauses; events go every change); resume triggers syncNow; pending count drains when online |
| SYNC-09 | P0 | Manual cloud backup bypasses throttle | 1) Back up to cloud (BACKUP-06) 2) Change data, immediately tap "Back up to cloud now" again | Second manual backup pushes a new cloud version immediately despite the 6-hour automatic throttle; timestamp updates |
| SYNC-10 | P1 | Long offline event upload chunking | 1) Lab: generate > 500 pending events offline (bulk import + sales) 2) Reconnect | Client chunks uploads (250/batch; server cap 500/request) and all events land; peer device converges fully |
| SYNC-11 | P0 | Different shop on the same phone is paused, not merged | 1) Phone synced to shop-1 with data 2) Sign in as owner2 (different shop) on the same install without clearing data 3) Attempt sync | Sync pauses with: "This phone last synced a different shop, so sync is paused. Export a backup of the other shop first…" shop-1 data is **not** merged into shop-2 and vice versa; local records intact |
| SYNC-12 | P1 | Second shop on a clean phone stays isolated | 1) ENV-C sign in as owner2, create products/sales 2) ENV-A (shop-1) syncs 3) ENV-C syncs again | Each shop's devices only ever see their own records (server enforces shop scoping per API-03); no shop-1 record ever appears on ENV-C or vice versa |
| SYNC-13 | P0 | Expired sign-in pauses cloud sync safely | 1) Invalidate session server-side (AUTH-14 path) while changes pending 2) Attempt sync / record offline sales | Sync error explains sign-in expired, cloud backup paused, sign out/in + Sync now recovery; **sales stay saved locally** and sync after re-sign-in; no 401 retry storm |
| SYNC-14 | P0 | Offline oversell conflict reconciles via stock count | 1) P2 qty 1 (lab) 2) Both devices offline sell that last unit 3) Reconnect and sync both | Both sales exist (append-only; neither is dropped); quantity clamps at 0; the device whose ledger goes negative shows the conflict banner and POS blocks the product ("Reconcile stock"); owner stock count (ADJ-12) clears it |
| SYNC-15 | P0 | Owner-only catalog events enforced | 1) Attendant device: lab/tampered attempt to push a `productUpserted` event (or catalog edit path if exposed) 2) Owner edits a product price/name normally and syncs | Tampered attendant product event rejected server-side (403 `product_events_owner_only`); owner edit propagates to attendant devices with new price/name |
| SYNC-16 | P1 | Stale product edit does not regress newer edit | 1) Owner offline edits price to 950 2) Owner (other device) edits price to 975 and syncs first 3) First device reconnects and pushes its older edit | Both devices end at 975 (newer effective edit wins); the delayed older edit is ignored rather than regressing the catalog; clearing SKU/barcode/category likewise propagates as a clearing (newest wins) |
| SYNC-17 | P1 | Deferred events apply in order | 1) Lab: deliver a sale event to a device before the product-creation event for its product 2) Then deliver the product event | Sale is deferred, not lost and not half-applied; once the product arrives the sale applies with correct stock decrement |
| SYNC-18 | P1 | Concurrent closing same day: newest wins | 1) ENV-A and ENV-B (owner-role lab account) record different closings for today offline 2) Sync both | Both devices show one closing for the day: the one recorded latest; history has a single entry for that day |
| SYNC-19 | P1 | Concurrent purchase-order receipts surface over-receipt | 1) Order 10 units 2) Both devices offline receive overlapping quantities (e.g. 8 and 8) 3) Sync | Receipts apply once each; combined received (16) exceeds ordered (10) and the order is flagged "Over-received" instead of silently hiding the discrepancy |
| SYNC-20 | P1 | Sale recorded during snapshot download preserved | 1) Lab: slow network, fresh device bootstrap 2) Record a sale on the bootstrapping device while the cloud snapshot downloads 3) Sync completes | The in-flight local sale survives the union-merge bootstrap and syncs out; visible on the source device afterwards |
| SYNC-21 | P2 | 90-day event pruning gap re-bootstraps | 1) Lab: device offline while server prunes its missed events (> 90 days, beyond snapshot cursor) 2) Reconnect | Device detects the sequence gap and re-baselines from the snapshot via union-merge; no local records lost, no silent skipping |
| SYNC-22 | P2 | Damaged cloud snapshot not applied | 1) Lab: corrupt the stored cloud snapshot payload 2) Sync a fresh device | Error: cloud backup damaged, not applied; phone data unchanged; guidance to back up again from Shop tools; local/peer data untouched |

## 18. Persistence, recovery, and scale (PERSIST)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| PERSIST-01 | P0 | Everything survives kill/reopen | 1) Create one of each: product, sale, return, restock, PO, expense, adjustment, closing, stock count 2) Kill app, relaunch | All records, quantities, and totals identical after reopen (persistent store round-trip) |
| PERSIST-02 | P0 | Journal replay after snapshot lag | 1) Lab: record changes and kill the app before the coalesced snapshot write 2) Relaunch | Journaled events replay on top of the last snapshot; no mutation lost despite snapshot lag |
| PERSIST-03 | P0 | Damaged main DB auto-recovers | 1) Lab/emulator: corrupt the main DB state record, keep the `.backups` DB 2) Launch | App recovers from the newest valid phone backup, quarantines the damaged record, writes a `recovery` backup, and opens with recovered data; journal events after the backup replay on top |
| PERSIST-04 | P0 | Damaged DB with no backup fails safely | 1) Lab: corrupt main DB and remove backups 2) Launch | Clear error (damaged data, no usable backup; sign in to recover from cloud or restore a file); nothing silently wiped or seeded over |
| PERSIST-05 | P1 | Opening quantity survives catalog edits via ledger | 1) Add product with opening qty 10 2) Sell 3, restock 5 3) Open Stock movements | Ledger balance tracks opening + movements (10 − 3 + 5 = 12) matching on-hand; balance-after shown per movement |
| PERSIST-06 | P1 | Legacy backup formats decode | 1) Lab fixtures: restore v1 (no expenses) and v3 (no returns) backups (BACKUP-16/17) | v1 decodes with the legacy-expenses warning; v3 decodes without returns collection; current-version files round-trip byte-stable through export→restore |
| PERSIST-07 | P2 | Three-year scale sanity | 1) Lab: seed ~3 years of sales/restocks (or use `test/shop_scale_test.dart` dataset in-app via demo) 2) Record, encode backup, restore on a fresh install | Encode/restore completes without errors or truncation; snapshot validation passes; app remains responsive on Summary/Sales/Stock |
| PERSIST-08 | P2 | Large catalog paging/search performance | 1) Lab/demo: 1,000+ products 2) Search, sort, page, scroll POS and Stock | No multi-second jank or dropped input; cached derived views keep typing smooth; empty-result states still correct |
| PERSIST-09 | P2 | Android Auto Backup boundary | 1) Platform check on Android: enable Auto Backup, backup/restore app data to a fresh install (lab) | Shop database files are included in Auto Backup; session/sign-in preferences are excluded (user must sign in again; shop data may return via platform restore or cloud bootstrap) |

## 19. Platform admin (ADMIN)

Admins manage **accounts only**. Shop sales/revenue are never shown to admins; backup health shows metadata only (last snapshot time, version/event counts).

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| ADMIN-01 | P0 | Admin sign-in routes to admin shell | 1) Sign in as `admin@dukenyi.test` | "Dukenyi Admin" shell with Overview / Users / Onboard bottom nav; subtitle shows admin email; no shop UI |
| ADMIN-02 | P0 | Overview counts | 1) Open Overview | Stat cards Users (total), Shops, Owners, Attendants match the Users list totals; Recent users shows up to 10 newest accounts with role, suspended flag, shop id (truncated), and joined date |
| ADMIN-03 | P0 | No shop data visible to admin | 1) Inspect Overview, Users, Backup health | Only account/platform metadata; no sales, revenue, products, or snapshot contents anywhere; Backup health text states metadata-only |
| ADMIN-04 | P1 | Backup health stale flagging | 1) Lab shop with snapshot older than 14 days (or never) 2) View Backup health | Each shop row: owner email, snapshot date (or "never"), version and current-generation event counts; stale shops badged "Stale" (red), fresh shops "OK" |
| ADMIN-05 | P1 | Users filter and search | 1) Users tab 2) Role chips All/Owners/Attendants/Admins 3) Search by partial name and by partial email 4) Search nonsense | List filters correctly; nonsense shows "No users match."; rows show name/email, capitalised role, shop, joined date |
| ADMIN-06 | P0 | Onboard a new owner | 1) Onboard tab, role Owner, name/email/temp password ≥ 8 2) Create owner account | "User created: <email>"; lands on Users tab; the new owner can sign in and starts with a fresh empty shop (new shop id) |
| ADMIN-07 | P0 | Onboard an attendant into a chosen shop | 1) Onboard, role Attendant, pick an owner shop from the dropdown 2) Create 3) Sign in as that attendant | Attendant created in that shop; sign-in opens the attendant UI scoped to that shop's data |
| ADMIN-08 | P0 | Onboard validation | Try: (a) attendant with no shop selected (b) blank name / email without `@` (c) password under 8 chars (d) duplicate email | (a) "Choose the owner shop for this attendant." (b) name/valid-email message (c) at-least-8 message (d) "That email already has an account." |
| ADMIN-09 | P1 | Edit user name/role | 1) User row menu → Edit name / role 2) Change display name, Save 3) Try saving with a blanked name | "User updated."; new name shows in lists and at that user's next sign-in; Save disabled while name empty; Cancel changes nothing |
| ADMIN-10 | P0 | Suspend and reactivate | 1) Suspend a user, confirm (dialog states they are signed out everywhere and blocked; shop data stays) 2) That user tries to sign in and to restore a session 3) Reactivate 4) Sign in again | Suspended: sign-in shows the suspended message (AUTH-10); row shows "Suspended". Reactivated: sign-in works, shop data intact. Cancel on the dialog changes nothing |
| ADMIN-11 | P1 | Remove access vs suspend distinction | 1) Remove access for a test user, confirm 2) Try signing in as them | "Access removed for <email>."; sign-in now fails as no-profile (AUTH-11 wording); shop data remains in the database for shop members; the removed row disappears from Users |
| ADMIN-12 | P1 | Protecting self and other admins | 1) Inspect own row and the admin row in Users | Own row badged "You", other admin rows badged "Admin", neither offers Edit/Suspend/Remove; server also rejects self-modification and admin modification (API-08) |
| ADMIN-13 | P1 | Refresh and load failure | 1) Tap refresh icon 2) Lab: go offline, refresh / reopen admin | Refresh reloads overview/users/health; offline shows a friendly connection error with a Retry button; supplementary backup-health failure alone does not blank the overview |
| ADMIN-14 | P1 | Admin account screen | 1) Admin shell → Account icon | Shows admin name/email, "Administrator" badge/role, app version, Check for updates if configured, Sign out; no Shop ID or Shop data rows; sign-out confirm works as AUTH-16 |
| ADMIN-15 | P0 | Non-admin cannot use admin APIs | 1) Lab/API: call admin endpoints with owner/attendant JWTs (ENV-G) | 403 `admin_only` on overview, users CRUD, sync-health; friendly "Only the platform admin can do that." if surfaced |
| ADMIN-16 | P2 | Role edit consequences | 1) Edit an attendant to Owner (and back) in lab 2) Sign in as that user | Role change takes effect at next sign-in per server profile; verify shop scoping behaves sensibly and flag any data-visibility surprise as a defect candidate for product review |

## 20. Account page, app updater, and AI chat (APP)

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| APP-01 | P1 | Account identity display | 1) Menu → Account (each role) | Avatar initial from display name (fallback email / "Local preview"), name + email subtitle, role badge; long names/emails ellipsise without overflow |
| APP-02 | P1 | Manual update check, up to date | 1) Account → Check for updates (when configured) | "Checking for updates…" then "You are on the latest version." |
| APP-03 | P1 | Manual update check, newer release (Android) | 1) Lab release: publish a newer tagged APK asset 2) Check for updates 3) Read dialog, choose install/download path | Update dialog shows version + release notes (Markdown rendered as readable text, HTML line breaks handled); download/install proceeds over the existing install (same signing key); dismissing leaves the app usable |
| APP-04 | P2 | Update check not configured / failure | 1) Build without updater config → Account 2) Configured build with network blocked → check | (1) No Check-for-updates row when unconfigured (or "not configured for this build" if tapped in preview). (2) Friendly failure message; app unaffected |
| APP-05 | P2 | Automatic update prompt discipline | 1) Lab Android build with a pending release 2) Cold start (prompt appears once) 3) Dismiss, background/foreground, wait | At most one prompt per app session; re-checks occur on launch, on resume, and periodically (6 h) while open; non-Android platforms never auto-prompt |
| APP-06 | P2 | Version comparison correctness | 1) Lab releases: 2.3.9 → 2.3.10 (numeric, not lexical), equal version, older version | Newer patch/minor/major detected; equal/older are not offered as updates; APK asset preferred; universal asset fallback when no ABI-specific asset matches |
| CHAT-01 | P1 | Chat placeholder behaviour | 1) Chat tab (either role) 2) Read greeting 3) Send "How did we sell today?" | Greeting explains preview/not-connected; typing indicator (~700 ms) then the placeholder reply stating the AI is not connected and will use live shop data later; disclaimer advises confirming figures in Summary/Sales/Stock |
| CHAT-02 | P1 | Suggestion chips | 1) Tap each chip: "How did we sell today?", "What's low in stock?", "Top sellers this month", "Expenses this week" | Each sends as a user message and gets the placeholder reply; chips disabled while typing |
| CHAT-03 | P1 | Chat input guards | 1) Send button with empty/whitespace input 2) Type and send via keyboard action 3) Send a long multi-line question | Send button disabled for blank input; keyboard send works; message appears right-aligned; list auto-scrolls to the newest message |
| CHAT-04 | P2 | Chat is local-only UI | 1) Exchange messages 2) Restart the app 3) Reopen Chat | Conversation resets to the single greeting (no persistence, no network); no shop data is sent anywhere; both roles see the identical tab |

## 21. API and security appendix (API) — operator/tester with API client

These are not end-user UI flows; they verify the server contract the app depends on (`src/index.ts`). Use ENV-G with short-lived user tokens. All authenticated endpoints require a valid Bearer JWT plus an `app_users` profile.

| ID | Pri | Scenario | Steps | Expected result |
|---|---|---|---|---|
| API-01 | P0 | Unauthenticated rejection | 1) Call `/profile`, `/snapshot`, `/events`, `/attendants`, `/admin/overview` with no/invalid token | 401 `unauthorized`; no data returned |
| API-02 | P0 | Health and route index | 1) `GET /health` 2) `GET /` | Health returns ok/database true (branch info only, no secrets); index lists the public route surface |
| API-03 | P0 | Cross-shop isolation | 1) As shop-1 user, request shop-2 snapshot/events/versions and push events/snapshot for shop-2 | 403 `shop_mismatch` on every cross-shop attempt; shop-2 data untouched |
| API-04 | P0 | Suspended/no-profile enforcement | 1) Suspended user calls `/profile` and `/events` 2) Profile-less auth user calls same | 403 `account_suspended` / 403 `no_profile` respectively; suspended user's existing data preserved |
| API-05 | P0 | Attendant creation owner-only | 1) Attendant JWT calls `POST/GET /attendants` | 403 `owner_only` |
| API-06 | P0 | Attendant catalog events rejected | 1) Attendant pushes an events batch containing `productUpserted` | 403 `product_events_owner_only`; batch not partially applied in a way that changes the catalog |
| API-07 | P0 | Snapshot push protections | Try pushes as owner: (a) empty products+sales snapshot when cloud already has data, non-replace (b) stale generation (c) wrong `dataHash` (d) invalid schema version / missing collections / duplicate row IDs (e) attendant push with `replace: true` | (a) 409 `empty_snapshot_rejected` (b) 409 `stale_generation` (c) 400 `hash_mismatch` (d) 400 `invalid_snapshot` (e) 403 `replace_owner_only`; previous good version remains latest in all failure cases |
| API-08 | P0 | Admin self-protection and role guards | 1) Admin PATCH/DELETE self 2) Admin PATCH/DELETE another admin 3) Non-admin calls admin routes | Self-modify/delete and admin-modify rejected (400/403 friendly messages in UI); non-admin gets 403 `admin_only` |
| API-09 | P1 | Snapshot idempotent retry and versioning | 1) Push a snapshot with a fixed `versionId` 2) Retry the identical push (simulating a lost response) 3) Push a different payload under the same `versionId` | (2) 201 deduplicated, same version returned. (3) 409 `version_conflict`. Each genuinely new push appends an immutable version and advances the `shop_snapshots` pointer |
| API-10 | P1 | Snapshot size limits | 1) Push payloads approaching limits: raw > 25 MB, gzip-base64 > 15M chars, counts beyond caps (products 100k, sales 1M, etc.) | 413 `snapshot_too_large` / 400 `invalid_snapshot` as applicable; server never stores a truncated snapshot as latest |
| API-11 | P1 | Events batch validation | 1) Push > 500 events in one request 2) Unknown event type 3) Payload > 64 KB 4) Duplicate `eventId` within/across batches 5) Malformed `createdAt` | (1) 400 `invalid_body` (client chunks at 250 to stay under this) (2)(3)(5) 400 `invalid_event` (4) accepted count excludes duplicates (`on conflict do nothing`), `latestSeq`/`generation` consistent |
| API-12 | P1 | Events pull gap signalling | 1) Pull with `afterSeq` behind pruned history 2) Pull with `limit` bounds (0, 999, non-numeric) | Response reports `oldestSeq` so lagging devices detect the gap and re-bootstrap; limit clamps to 1..500 (default 200); events ascending by seq within the current generation only |
| API-13 | P2 | CORS preflight | 1) `OPTIONS` from a localhost origin and from an unknown origin | 204 with permissive headers for no-origin/null, echoed origin + credentials only for localhost/preview origins; no credentialed wildcard |

## 22. End-to-end day-in-the-life scripts (E2E)

Run these on real devices after the section suites pass. Each script is a realistic shop day; verify money and stock reconcile at every checkpoint.

### E2E-01 — Owner morning-to-close (single device, online)

1. Sign in as owner. Summary Today is zeroed for a fresh test day (or matches seeded data).
2. Stock: add a new product; restock P2 via Restock (RESTOCK-01 numbers).
3. Shop tools → Restock checklist: create a PO for P3 (deselect any other suggested products) to Supplier "Acme Ltd" due in 3 days (PO-01).
4. Record EXP-01 rent expense.
5. POS: attendant-style sale is owner's too — cash sale PAY-02, then M-Pesa sale PAY-05, then a discounted sale PAY-10.
6. Sales history: void the cash sale with a reason (SALES-10), then return one item from the M-Pesa sale restocked (SALES-14).
7. Stock count P4 after a "found 2 missing" scenario (ADJ-07).
8. Daily closing: actuals = expected − 200 cash counted short (DAILY-01/02); save.
9. Checkpoints: Summary Today totals = Σ non-voided sales − returns; Financial details profit = gross − expenses; Sales KPI counts match; Stock quantities match a hand tally.
10. Backup and restore: phone backup (BACKUP-02), cloud backup (BACKUP-06), export ZIP (BACKUP-18) and verify all three artifacts.

### E2E-02 — Attendant offline day, owner reconciliation (two devices)

1. Both phones synced and online at start; confirm identical stock.
2. Airplane mode on ENV-B all day: attendant records 5 sales (mix cash/M-Pesa) and sees POS sync warnings only per SYNC-02 (no false alarms while merely pending).
3. Owner on ENV-A (online) records 2 sales, edits one product price, and restocks the out-of-stock P3.
4. Attendant reconnects in the evening; owner syncs. Verify SYNC-03 convergence: identical sales lists and stock, new price in the attendant POS, P3 now sellable on the attendant device; no duplicates after extra sync cycles.
5. Owner voids one of the attendant's sales with a reason (SALES-10) and records a partial return on another (SALES-14); attendant syncs and sees both effects.
6. Owner runs a stock count (ADJ-07 with Sync first, ADJ-09) — zero variances expected if the day was clean; Daily closing reconciles cash/M-Pesa including the return (DAILY-01).

### E2E-03 — Lost/broken phone recovery

1. Fully sync ENV-A (cloud backup BACKUP-06 with a known timestamp).
2. Record 2 more sales on ENV-A **offline only** (cloud-unaware), export a file backup (BACKUP-12) before "losing" the phone.
3. Simulate loss: fresh ENV-C, sign in as owner. Bootstrap brings back everything up to the cloud backup (LAUNCH-03) — the 2 offline-only sales are absent here by design.
4. Restore the exported file on ENV-C (BACKUP-14). Verify all records including the 2 sales now present.
5. Record a new sale on ENV-C, sync ENV-A's replacement (reinstall ENV-A, sign in): both devices converge on the restored timeline; pre-loss records do not resurrect or duplicate.

### E2E-04 — Month-end reconciliation

1. Using seeded/demo data spanning multiple periods: Summary This month vs Sales history This month net vs Product performance Last 30 days vs Daily closings for the month vs expenses CSV (BACKUP-20) and ZIP contents (BACKUP-18).
2. Cross-foot: net sales (history KPI) = cash + M-Pesa (summary, returns applied by refund method and return date); profit ties to Financial details; every closing's expected matches that day's history subtotal.
3. Any mismatch: isolate by day using Sales custom range (SALES-04) and the sales CSV ledger (BACKUP-19) before filing.

### E2E-05 — New shop onboarding (admin → owner → attendant → fresh device)

1. Admin onboards owner (ADMIN-06). Owner signs in to an empty shop.
2. Owner adds baseline products (§2.2), records first sales, creates attendant (TOOLS-03).
3. Attendant signs in on ENV-B: bootstraps the shop, records a sale offline, syncs later (SYNC-03 subset).
4. Owner backs up to cloud; fresh ENV-C signs in as owner and bootstraps identical data (SYNC-05).
5. Admin Overview shows the new shop in Backup health with fresh timestamp and correct counts; admin sees no sales data (ADMIN-03).

## 23. Exploratory charters (45–60 minutes each)

| ID | Charter | Focus prompts |
|---|---|---|
| EXPLORE-01 | "First-day shopkeeper" | Fresh install to first sale with no instructions: where do you get stuck? Are empty states actionable? Is demo/live distinction discoverable? |
| EXPLORE-02 | "Rush hour POS" | Rapid-fire selling: keyboard open/closed, scanning codes, quantity edits, payment switches. Watch for lost cart state, mis-totals, or focus glitches |
| EXPLORE-03 | "Anxious owner" | Backup screens, restore dialogs, sync warnings: does the wording ever imply data loss that will not happen (or hide loss that will)? |
| EXPLORE-04 | "Untrusted attendant" | Try every route an attendant is **not** supposed to reach (menus, deep actions, tampered flows). Anything reachable is a finding |
| EXPLORE-05 | "Bad network day" | Flaky Wi-Fi toggling every few seconds during sales, sync, backup, restore, import, and auth. Look for duplicates, half-applied states, stuck spinners |
| EXPLORE-06 | "Big and old data" | Demo/3-year data: search, paging, PDF-less receipt copy, CSV export sizes, restore times. Note slow screens with timings |
| EXPLORE-07 | "Fat fingers and accessibility" | Small text, long product names at 1.3× font scale, one-handed reach, TalkBack/VoiceOver labels on icon buttons, colour-only status pills (voided vs paid) |

## 24. Entry and exit criteria

**Entry:** `flutter analyze` clean; `flutter test` green; backend deployed (`npm run db:migrate`, Function deployed) **before** testing builds that depend on new endpoints; `npm run backup:check` passes; test accounts allowlisted; baseline data (§2) recreated.

**Exit (release-ready):** all P0 scenarios pass on Android hardware (owner + attendant + admin), the two-phone drill (SYNC-03) and recovery drill (E2E-03) pass back-to-back after any sync/backup-affecting change, no open P0/P1 defects, and every exported-artifact format (JSON, ZIP, CSVs) has been opened and verified in this cycle.

**Defect report template:** Title (with scenario ID) · Build/flavour · Device/network · Account+role · Steps · Expected · Actual · Evidence (screenshot/video, sale reference, counts) · Workaround if any.

---

## Appendix A — Automated coverage map (for traceability)

Existing automated tests already verify the store/API rules behind many scenarios below; manual runs must still confirm the UI/device behaviour end-to-end (file pickers, airplane mode, two phones, server round-trips).

| Test file | Covers (scenario counterparts) |
|---|---|
| `test/mock_shop_store_test.dart` | Sale stock/summary/price snapshots (PAY-16), discount/return totals (PAY-09..12, SALES-19), atomic invalid sale (PAY-15), safeguards (PAY-03/06/07/13), SKU/barcode uniqueness (STOCK-04/05), restock weighted cost (RESTOCK-01), catalog edit keeps quantity (STOCK-09) |
| `test/widget_test.dart` | Tab order (ROLE-01/02), summary hierarchy (SUM-01), stock filters/search/sort/pagination (STOCK-11..14), restock preview (RESTOCK-01), mobile checkout quantities (POS-13/14), cash change (PAY-02), expenses + movements (EXP-01, ADJ-05), attendant preview (ROLE-02/04/05) |
| `test/sales_history_test.dart` | History date filters + details (SALES-01..05, 13), partial return (SALES-14) |
| `test/persistent_shop_store_test.dart` | Reopen persistence incl. returns/POs (PERSIST-01) |
| `test/data_protection_test.dart` | Backup v1/v2 + tamper detection (BACKUP-16), v3 compatibility (PERSIST-06), CSV escaping (BACKUP-19), ZIP contents (BACKUP-18), retention (BACKUP-23), snapshot merge unions/void-wins/cost blending/over-receipt (SYNC-03/19), damaged-state recovery (PERSIST-03) |
| `test/shop_events_test.dart` | Journal emission + idempotent remote apply (SYNC-04), return events (SALES-14/15), negative ledger (SYNC-14), count variance (ADJ-07), PO sync-once (PO-04/05), deferred events (SYNC-17), stale edits (SYNC-16), journal replay/prune/bootstrapping (SYNC-06/21, PERSIST-02), chunked uploads (SYNC-10), download-time sale preservation (SYNC-20) |
| `test/shop_scale_test.dart` | Three-year encode/restore (PERSIST-07) |
| `test/demo_shop_seed_test.dart` | Demo dataset breadth (LAUNCH-05) |
| `test/shop_data_config_test.dart` | Live/demo shop-scoped separation (LAUNCH-06/07, SYNC-12) |
| `test/neon_session_test.dart`, `test/neon_config_test.dart` | Developer cached-session flags (AUTH-12/13, LAUNCH-07), release endpoint config (LAUNCH-08) |
| `test/chat_ui_test.dart` | Chat placeholder echo (CHAT-01) |
| `test/updater_test.dart` | Release-notes rendering, version comparison, APK asset selection (APP-03/06) |

## Appendix B — Operator/server checks referenced by scenarios

| Check | Command / action | Used by |
|---|---|---|
| Apply DB schema | `npm run db:migrate` | Entry criteria; API-07..12 |
| Verify snapshot pipeline | `node --env-file=.env.local scripts/verify-snapshot.mjs` | BACKUP-06/08, SYNC-05 |
| Prune snapshot versions | `node --env-file=.env.local scripts/prune-snapshot-versions.mjs` | BACKUP-23 |
| Encrypted dump check | `npm run backup:check` (downloads + decrypts newest dump, read-only) | Entry criteria |
| Encrypted dump create | `npm run backup:dump` (requires `BACKUP_ENCRYPTION_KEY` stored safely offline) | BACKUP-23 ops variant |
| Build checks | `flutter analyze && flutter test` | Entry criteria |
| Deploy Function before dependent app builds | `neon deploy --env .env.local` | Entry criteria |

> Operator recovery note (not a user scenario): restoring an operator dump additionally needs a fresh Neon snapshot first and `CONFIRM_RESTORE_DUMP=YES` (`scripts/restore-dump.mjs --apply`). Dumps contain shop data and app profiles, not Neon Auth accounts; restoring into the same Neon project is the supported path.
