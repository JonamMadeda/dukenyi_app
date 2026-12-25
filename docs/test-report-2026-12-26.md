# Dukenyi — Test Execution Report

| Item | Detail |
|---|---|
| Date | 2026-12-26 |
| Scenarios source | `docs/user-scenarios.md` (283 table scenarios + 5 E2E scripts + 7 exploratory charters = 295 items) |
| Code under test | HEAD `b1d6c4b` **plus uncommitted working-tree changes** (10 modified files under `lib/`, plus untracked `lib/theme/dukenyisizes.dart` which predates this run). Results apply to the working tree, not to a clean checkout — see OBS-06 |
| Toolchain | Flutter 3.50.3 (stable), Dart 3.14.3, Node v24.13.0 / npm 11.6.2 |
| Tester environment | Windows workstation only. No emulator, physical devices, or live test-account credentials were used in this run |

## Verdict

**Automated quality gate: PASS.** `flutter analyze`, the full `flutter test` suite (67/67), a 9-case ad-hoc probe suite, TypeScript compilation, and the operator backup check all pass with no failures.

**Manual certification: NOT COMPLETE.** 143 of 283 table scenarios require environments that were not available here (two phones, airplane mode, live Neon Auth/admin accounts, Android release builds, lab DB corruption, file pickers on device). They were **not executed** and must not be read as passed. One further scenario produced a product-spec discrepancy (RESTOCK-05, OBS-01).

**Release recommendation: CONDITIONAL.** Do not sign off on the P0 manual scenarios listed in §5 until they have been run on devices against a live backend.

## 1. What was actually executed

| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | PASS — "No issues found!" (11.4 s) |
| Automated test suite | `flutter test` (67 tests: 51 unit/store, 13 widget/UI, 1 scale, 2 config/session — see Appendix A of the scenarios doc) | PASS — **67/67 passed** ("All tests passed!") |
| Ad-hoc probe suite (temporary, removed after run) | `flutter test test/_scenarios_probe_test.dart` — CSV import planner (5 cases), daily-closing store logic (2 cases), discount 10% boundary + future-expense rejection (2 cases) | PASS — **9/9 passed** (first run had 1 probe-side failure caused by mock-seed sales polluting the closing baseline; corrected probe used an empty store and passed) |
| Server compilation | `npm run build` (`tsc --noEmit`) | PASS — exit 0, no errors |
| Operator backup verification | `npm run backup:check` (read-only; downloads and decrypts the newest encrypted dump) | PASS — "VERIFY OK: dump decrypts and parses. No changes made." |
| Scale evidence (from suite) | `test/shop_scale_test.dart` output during run | 32,850 seeded sales: record 972 ms, encode 410 ms, JSON 9,230,953 bytes, gzip 776,053 bytes, hash 848 ms, restore 1,040 ms, snapshot-write-on-close 516 ms |
| Code inspection for manual-only behaviour | Source review of `lib/main.dart`, sync service, stock/attendant/admin screens, `src/index.ts` | 5 observations raised (OBS-01…05, §4). Inspection alone was **not** counted as execution |

No live Neon API calls were made with user credentials in this run (no test tokens were minted, no admin/owner/attendant accounts were signed into, no devices were paired). The only live-system interaction was the read-only `backup:check` above.

## 2. Status definitions

| Status | Meaning |
|---|---|
| **A — Automated pass** | The scenario's decisive behaviour is directly exercised by a passing automated test (unit, store, fake-sync, or widget) in the executed suite or probe |
| **P — Partial** | A passing automated counterpart verifies the core logic (usually store/fake level), but the scenario's UI, device, file-picker, or live-server portion was not executed |
| **N — Not run** | Not executed in this environment; requires devices, live accounts/server, a release build, or lab manipulation. Listed in §5/Appendix B as the remaining manual pass |
| **F — Finding** | Scenario run/inspected and the product behaviour differs from the scenario/README expectation; see §4 |

## 3. Results by section (283 table scenarios)

| Section | Total | A | P | N | F |
|---|---|---|---|---|---|
| LAUNCH (launch/bootstrap/demo) | 10 | 1 | 7 | 2 | 0 |
| AUTH (authentication/session) | 20 | 0 | 2 | 18 | 0 |
| ROLE (navigation/permissions) | 10 | 4 | 2 | 4 | 0 |
| SUM (owner summary) | 14 | 3 | 7 | 4 | 0 |
| STOCK (products/import) | 23 | 7 | 11 | 5 | 0 |
| RESTOCK | 5 | 1 | 2 | 1 | 1 |
| PO (purchase orders) | 10 | 0 | 5 | 5 | 0 |
| ADJ (adjustments/movements/counts) | 12 | 0 | 3 | 9 | 0 |
| POS (browsing/cart) | 17 | 4 | 5 | 8 | 0 |
| PAY (checkout/payments/discounts) | 22 | 4 | 12 | 6 | 0 |
| SALES (history/voids/returns) | 23 | 2 | 10 | 11 | 0 |
| EXP (expenses) | 8 | 2 | 3 | 3 | 0 |
| DAILY (closing/performance) | 9 | 0 | 5 | 4 | 0 |
| TOOLS (shop tools/attendants) | 7 | 0 | 0 | 7 | 0 |
| BACKUP (backup/restore/exports) | 23 | 1 | 11 | 11 | 0 |
| SYNC (offline/multi-device) | 22 | 7 | 6 | 9 | 0 |
| PERSIST (persistence/scale) | 9 | 5 | 2 | 2 | 0 |
| ADMIN (platform admin) | 16 | 0 | 0 | 16 | 0 |
| APP + CHAT (account/updater/chat) | 10 | 2 | 3 | 5 | 0 |
| API (server contract, appendix) | 13 | 0 | 0 | 13 | 0 |
| **Total** | **283** | **43 (15%)** | **96 (34%)** | **143 (51%)** | **1** |

Plus, separately: **E2E-01…05 — all Not Run** (device day-scripts) and **EXPLORE-01…07 — all Not Run** (manual charters). Grand total items accounted for: 295.

Strongest automated coverage is exactly where the money/stock risk is: sale atomicity and price snapshots, discount/cash/M-Pesa safeguards, returns proration, event journal idempotency/replay/deferral, snapshot merge, backup integrity, and 3-year scale. Weakest coverage is everything needing a real server session or a second device: auth flows, admin console, attendant-account creation, cloud backup/restore against live Neon, and the server API contract itself (API section has compile-only evidence).

## 4. Findings and observations

### OBS-01 — Medium — Attendants have no restock entry point (RESTOCK-05 = F)

The README two-phone drill instructs the attendant phone to record a restock offline, and the store/event layer fully supports `restockCreated` from any actor. The current UI does not: the attendant stock view is a read-only low-stock list (`AttendantStockScreen`, `lib/screens/attendant_dashboard.dart`), and `RestockForm` is only reachable from the owner `StockScreen`. Either implement attendant restock (and a PO-receive path, which has the same owner-only UI reachability) or correct the README/drill. Affected scenarios: RESTOCK-05, SYNC-03, E2E-02 (all written to exercise restock on the owner device meanwhile).

### OBS-02 — Medium-low — Foreground sync polling is defined but never enabled

`ShopSyncService.setForegroundPolling()` (`lib/sync/shop_sync_service.dart:85`) implements 45-second foreground polling with retry backoff, but it has **no callers** anywhere in `lib/`. In practice an open app pulls peer changes on resume, after its own local changes (debounced push), on pause, and on manual sync — but not while sitting open on Summary/POS. Confirm with product: wire polling up (e.g. while POS/dashboard is foreground) or remove the dead code and document the resume-based behaviour. Affected scenario: SYNC-08 (Not Run; needs a two-device confirmation run).

### OBS-03 — Medium — Switching Neon accounts on one install reopens the previous shop's local DB (needs device confirmation)

`main.dart` always opens the single live database `dukenyi.db` for signed-in users (`lib/main.dart:135`); the shop-scoped `ShopDataConfig.liveDatabaseNameFor()` helper exists and is unit-tested but is not used by the app bootstrap. The active-shop guard pauses *sync* for a mismatched shop (SYNC-11, by design), but the previous shop's records are still the opened local store until that guard surfaces. Risk: a user who signs into shop-2 on a shop-1 phone can view (and locally record into) shop-1's dataset before noticing sync is paused. Recommended device verification: sign into a second shop on a stocked install, record a sale, and confirm where it lands and what the UI shows. Affected scenarios: SYNC-11, SYNC-12, LAUNCH-06.

### OBS-04 — Low — CSV import "Update existing" preview shows the file quantity, not the preserved quantity

In update mode the import preview subtitles each row with `decision.product.quantity` "in stock" (`lib/screens/stock_screen.dart:351`), which for updates is the CSV quantity (probe-verified: planned quantity 999 for an existing product with 10 on hand). The store correctly preserves the existing quantity on save (STOCK-18 store behaviour PASS via probe), so the preview misleads. Show the matched product's current quantity for update rows. Affected scenario: STOCK-18.

### OBS-05 — Low — Admin "break-glass" documented in code but not implemented

The admin dashboard header comment describes an audited break-glass action requiring a reason, and a `reason_required` message mapping exists, but there is no such action in the UI or API surface used. Documentation/code drift: implement it or remove the comment. No scenario depended on it; shop-data privacy for admins (ADMIN-03) holds in the current UI by absence of any shop-data surface.

### OBS-06 — Info — Results apply to a dirty working tree

At run time the tree had 10 modified `lib/` files plus an untracked `lib/theme/dukenyisizes.dart` (127 insertions, 67 deletions vs HEAD `b1d6c4b`), none of them created by this test run. Re-run `flutter analyze && flutter test` on the committed tree before release sign-off.

### OBS-07 — Info — Uncovered screens (no widget tests)

No automated widget coverage exists for: `AuthScreen`, `AdminDashboardScreen`, `AttendantAccountsScreen`, `DailyClosingScreen`/`ProductPerformanceScreen`/`StockCountScreen`, `BackupScreen`, `PurchaseOrdersScreen`, `AccountScreen`, and the update dialog. Store logic under several of these is covered (closing/counts via probe and events tests), but the screens themselves are manual-only today. This is the main reason AUTH/ADMIN/TOOLS/DAILY/BACKUP show high Not-Run counts despite a green suite.

## 5. Remaining manual pass (must-run before release sign-off)

Run on Android hardware (owner + attendant + admin), live backend, in this order:

1. **Auth/session (P0):** AUTH-01, AUTH-02, AUTH-03, AUTH-07, AUTH-10, AUTH-12, AUTH-13, AUTH-14, AUTH-16, AUTH-17.
2. **Two-device sync (P0):** SYNC-03 (core drill), SYNC-05 (fresh-device bootstrap), SYNC-11 + OBS-03 device confirmation, SYNC-13, SYNC-15; then E2E-02 and E2E-03.
3. **Cloud backup/restore (P0):** BACKUP-06, BACKUP-07, BACKUP-08, BACKUP-09, BACKUP-12, BACKUP-13, BACKUP-14, BACKUP-15, BACKUP-18 (open the ZIP on desktop).
4. **Admin (P0):** ADMIN-01, ADMIN-06, ADMIN-07, ADMIN-10, ADMIN-11, ADMIN-15 (API client), E2E-05.
5. **API contract (P0):** API-01, API-03, API-04, API-05, API-06, API-07, API-08 with ENV-G tokens.
6. **Day scripts:** E2E-01 and E2E-04 (reconciliation), E2E-03 (loss/recovery).
7. **Resolve or accept:** OBS-01 (attendant restock), OBS-02 (polling), OBS-03 (account switching), OBS-04 (import preview).

## Appendix A — Per-scenario status index

Status key per §2. Every ID from `docs/user-scenarios.md` appears exactly once.

| Section | A (automated pass) | P (partial) | N (not run) | F |
|---|---|---|---|---|
| LAUNCH | 10 | 01, 02, 03, 05, 06, 07, 08 | 04, 09 | — |
| AUTH | — | 12, 13 | 01–11, 14–20 | — |
| ROLE | 01, 02, 04, 05 | 06, 07 | 03, 08, 09, 10 | — |
| SUM | 05, 13, 14 | 01, 02, 03, 04, 06, 07, 10 | 08, 09, 11, 12 | — |
| STOCK | 04, 05, 06, 09, 11, 12, 14 | 01, 10, 13, 16, 17, 18, 19, 20, 21, 22, 23 | 02, 03, 07, 08, 15 | — (18 has OBS-04) |
| RESTOCK | 01 | 03, 04 | 02 | 05 (OBS-01) |
| PO | — | 01, 04, 05, 07, 08 | 02, 03, 06, 09, 10 | — |
| ADJ | — | 05, 07, 12 | 01, 02, 03, 04, 06, 08, 09, 10, 11 | — |
| POS | 01, 05, 10, 13 | 02, 12, 14, 16, 17 | 03, 04, 06, 07, 08, 09, 11, 15 | — |
| PAY | 02, 05, 15, 16 | 01, 03, 06, 07, 09, 10, 11, 12, 13, 14, 17, 20 | 04, 08, 18, 19, 21, 22 | — |
| SALES | 14, 19 | 01, 02, 09, 10, 12, 13, 15, 17, 21, 23 | 03, 04, 05, 06, 07, 08, 11, 16, 18, 20, 22 | — |
| EXP | 01, 08 | 03, 04, 07 | 02, 05, 06 | — |
| DAILY | — | 01, 03, 04, 05, 06 | 02, 07, 08, 09 | — |
| TOOLS | — | — | 01–07 | — |
| BACKUP | 18 | 02, 06, 12, 13, 14, 15, 16, 17, 19, 20, 23 | 01, 03, 04, 05, 07, 08, 09, 10, 11, 21, 22 | — |
| SYNC | 04, 06, 10, 16, 17, 19, 20 | 01, 03, 05, 07, 14, 21 | 02, 08, 09, 11, 12, 13, 15, 18, 22 | — (08: OBS-02, 11: OBS-03) |
| PERSIST | 01, 02, 03, 06, 07 | 05, 08 | 04, 09 | — |
| ADMIN | — | — | 01–16 | — |
| APP | 06 | 03 | 01, 02, 04, 05 | — |
| CHAT | 01 | 02, 03 | 04 | — |
| API | — | — | 01–13 | — |
| E2E | — | — | 01–05 | — |
| EXPLORE | — | — | 01–07 | — |

## Appendix B — Evidence index

| Evidence | Source |
|---|---|
| 67/67 `flutter test` pass | Run 2026-12-26, this report §1 (suite files listed in scenarios doc Appendix A) |
| Probe 9/9 (CSV import planner, closing logic, discount boundary, future-expense) | Temporary `test/_scenarios_probe_test.dart`, executed and removed 2026-12-26; re-creatable from §1 descriptions |
| `flutter analyze` clean; `tsc --noEmit` clean | §1 |
| `npm run backup:check` VERIFY OK | §1 (read-only against configured Neon dump storage) |
| Scale metrics (32,850 sales) | `test/shop_scale_test.dart` console output during the run |
| OBS-01 | `lib/screens/attendant_dashboard.dart` (read-only list), `lib/screens/stock_screen.dart` (only `RestockForm` entry), README two-phone drill |
| OBS-02 | `lib/sync/shop_sync_service.dart:85` — `setForegroundPolling` has no callers in `lib/` |
| OBS-03 | `lib/main.dart:135` (always opens `dukenyi.db`), `lib/repositories/shop_data_config.dart:19` (`liveDatabaseNameFor` unused by bootstrap) |
| OBS-04 | `lib/screens/stock_screen.dart:351`; probe-verified planned-vs-saved quantity |
| OBS-05 | `lib/screens/admin_dashboard_screen.dart:13-16` comment vs absence of break-glass UI |
