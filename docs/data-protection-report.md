# Dukenyi data protection — verification report

**Date:** 22 December 2026
**Scope:** everything built in Phases 0–2 and the free-tier hardening
(local backups, cloud copies, phone-to-phone sync, weekly locked dumps).

---

## Update — 22 December 2026 09:53 UTC

All code-side fixes from the report were verified against the repository:

- **F1** Compression + 7-day local retention — implemented (`backup_compression_io.dart`, `backup_retention.dart:43`).
- **F3** Coalesced snapshot writes (no per-sale full rewrite) — implemented (`persistent_shop_store.dart:518-523`); scale test exists (`test/shop_scale_test.dart`).
- **F4** Cloud 7-day version retention — implemented (`src/index.ts:289`; `scripts/prune-snapshot-versions.mjs:38`).
- **F5** Flush-before-cursor — implemented (`shop_sync_service.dart:376-380`).
- **F6** Product-edit timestamp guard — implemented (`local_shop_store.dart:336-341`; `snapshot_merge.dart:26-37`).
- **F7** 90-day synced journal prune — implemented (`persistent_shop_store.dart:426-447`).
- **F8** Cloud restore list month-group paging — implemented (`daily_tools_screen.dart:868-892`); default `listCloudVersions` limit bumped 50→200 to match server cap (`shop_sync_service.dart:464`).
- **F9** v1 backup expense warning — implemented (`shop_backup.dart:111`; `daily_tools_screen.dart:832-835`).
- **F10** Expenses spreadsheet export button — implemented (`daily_tools_screen.dart:1000-1003`; `shop_csv.dart:41-56`).
- **F11** Export privacy warning — implemented (`daily_tools_screen.dart:942-944`).

Server-side type check (`npm run build` / `tsc --noEmit`) passes clean.

Flutter/Dart tests could not be run here (Flutter not installed on this machine).

### Remaining manual items
- **F2** Two-phone live drill — needs two real phones signed into the live server.
- **F12** Monthly check of `%LOCALAPPDATA%\Dukenyi\backup-dump.log`.
- **F13** Recreate Neon Auth login accounts when restoring into a brand-new project.
- **F14** `neon snapshots delete dukenyi-phase2-baseline` when the free snapshot slot is needed.
- **F15** Add "confirm live build" (`SHOP_DEMO_DATA=false`) to the release checklist.

---


## Bottom line

**Overall: WATCH — the protections are built, tested in the lab, and
deployed, but they have not yet been exercised with two real phones
signed in to the live server.** Nothing found is an emergency. The
important remaining work is (1) one real-world drill with real phones,
and (2) a few efficiency fixes so costs/storage stay inside free limits
as shops and years of records grow.

Think of your shop records as a physical sales book:

- The **phone** holds the working book. It is saved there first, always —
  the till never waits for the internet.
- The phone also keeps **dated photocopies** of the book (daily, weekly,
  monthly), so a damaged working book can be rebuilt.
- **Cloud copies** of the whole book are stored safely, with old copies
  kept so you can go back to “the book as it was in March”.
- When the owner's phone and the attendant's phone both record sales,
  they exchange **single-message updates** (one sale at a time) instead
  of swapping whole books, so neither phone overwrites the other's sales.
- Once a week, a **locked parcel** (encrypted database dump) is stored
  off the phone and off the main database, in case both are lost.
- The admin can see sticky notes (“last backed up on Tuesday”) but can
  **never** read any shop's records.

All of that currently costs **$0** on the free tier.

## What was tested today, and the results

| Check | Result |
| --- | --- |
| App code health scan (analyzer) | PASS — no issues |
| Automated tests (32) | PASS — all passing |
| Server code type check | PASS |
| Weekly dump script (syntax + real decrypt) | PASS — latest dump downloads, decrypts, and parses with expected counts |
| Older-dump pruning logic | PASS — tested earlier with synthetic data (kept the correct copies, deleted the rest) |
| Live server health | PASS — Deployment 14 active, health endpoint OK |
| Unauthenticated access to private endpoints | PASS — correctly refused (401) |
| Android app build | PASS (built earlier; needs the skip flag below) |

The automated tests cover, in plain words: saving and reopening records;
recovering sales after the main phone copy is deliberately damaged;
backup files detecting tampering; old-format backups still opening;
spreadsheet export; keeping the right backup copies and deleting the
rest; two phones merging sales without losing either side's; a void on
one phone staying voided on the other; messages arriving out of order;
a phone that was offline a long time catching up from a snapshot; and
the journal of unsynced messages surviving an app restart.

## What has NOT been tested yet (please read)

1. **Two real phones signed in to the live server.** All sync tests used
   a fake server in the test code. Your development database currently
   shows **0 cloud versions and 0 events**, because no signed-in app has
   synced yet. This is the single most valuable remaining test:
   attendant sells offline → owner sells offline → both reconnect →
   both phones show both sales.
2. **A real Android phone backup/uninstall cycle.** Google's automatic
   backup is switched on in the app, but nobody has yet uninstalled and
   reinstalled on a real handset to confirm the records come back.
3. **Restoring a dump for real (`--apply`).** Dumps are verified by
   decrypting them (read-only). The actual restore-into-database path
   has been reviewed but not executed against a real database.
4. **Speed with 3 years of records.** Nobody has measured how long a
   sale takes to save when the book contains three years of history
   (see finding F3).
5. **iPhone.** The project is Android-first; iOS behaviour is untested.

## Findings, in priority order

### A. Fix before inviting many shops

**F1. Phone backup copies are numerous and uncompressed.**
The phone keeps roughly 70 full copies (every day for 30 days, plus
weeklies and monthlies). After a year or three, those copies — each the
size of your entire history — can fill a noticeable chunk of phone
storage, and they exceed Google's 25 MB automatic-backup limit, so that
safety net quietly stops applying.
*Suggested fix:* compress each backup copy (sales data compresses very
well) and trim daily copies from 30 days to 7–14. **Effort: small.**

**F2. The live two-phone test is still outstanding** (see above).
*Suggested fix:* a 30-minute manual drill, then record sales on both
phones offline, reconnect, and confirm convergence. **Effort: small,
but needs two handsets/devices.**

**F3. Every sale rewrites the entire history file.**
Saving one sale currently rewrites the whole book. With a week of data
that is instant; with three years it may become a visible pause at the
till, and every automatic cloud snapshot costs the same again.
*Suggested fix:* measure with a synthetic 3-year dataset first. If slow,
move the working book to a proper incremental database (SQLite) — the
event journal already contains everything needed for that move.
**Effort: medium (measurement), large (only if needed).**

**F4. Cloud keeps a full copy of the book for every push for 30 days.**
With many shops this can exceed the free 1 GB database storage.
*Suggested fix:* keep daily cloud copies for 7 days instead of 30
(monthlies still kept 3 years), or store one compressed copy per day.
**Effort: small.**

### B. Fix soon

**F5. Tiny crash window when receiving the attendant's sales.**
When a phone applies sales received from another phone, it marks them
“received” a split-second before the updated book is guaranteed written
to disk. If the app is killed in exactly that moment, the phone may
forget those sales until the next full catch-up. Rare, but real.
*Suggested fix:* write the book to disk first, then advance the
“received” marker. **Effort: small.**

**F6. Product edits use “last to arrive wins”.**
If the owner changes a price at 9am, and an attendant's phone that was
offline since yesterday later syncs an older product edit, the older
edit can overwrite the newer price. (Sales, voids, and stock counts do
not have this problem.)
*Suggested fix:* when applying a product edit, ignore it if it is older
than the edit already on the phone. **Effort: small.**

**F7. The phone's message journal is never cleaned.**
Synced messages are kept forever on the phone. Over years this grows,
though slowly.
*Suggested fix:* delete synced messages older than 90 days once they are
safely inside a snapshot. **Effort: small.**

### C. Small items and polish

**F8. The in-app restore list shows only the 50 newest cloud copies.**
Monthlies older than that can't be picked in the app (the server still
keeps them). *Fix:* page through by month. **Effort: small.**

**F9. Very old (v1) backup files lose expenses when restored.**
Files made by the earliest app versions restore products and sales but
silently drop expenses. *Fix:* carry the expenses over, or warn for v1
files. **Effort: small.**

**F10. An expenses spreadsheet exists in code but has no button.**
Either add the button next to the sales spreadsheet export, or remove
the unused code. **Effort: trivial.**

**F11. Exported backup files are readable by anyone holding them.**
The app should say so plainly next to the export button (“anyone with
this file can read your shop records — keep it private”). The locked
weekly dump does not have this problem. **Effort: trivial.**

**F12. The weekly locked dump only runs when this PC is on and logged
in** (Mondays 03:00). Skipped weeks are silent. *Fix:* glance at
`%LOCALAPPDATA%\Dukenyi\backup-dump.log` monthly, or in future move dump
creation into the serverless function. **Effort: trivial (habit).**

**F13. Restoring a dump does not recreate login accounts.**
Dumps cover shop data and app profiles, but logins themselves live in a
separate Neon Auth store. Restoring into the *same* project is fine;
restoring into a brand-new project also needs the accounts recreated.
This is documented in the restore script. **Effort: documentation only.**

**F14. The one free manual Neon snapshot slot is used** by
`dukenyi-phase2-baseline`. Delete it (`neon snapshots delete
dukenyi-phase2-baseline`) whenever you want the slot for a manual
snapshot before risky work. **Effort: trivial.**

**F15. Demo data is isolated by an explicit build flag and developer
allowlist.** `SHOP_DEMO_DATA` now defaults to false; Neon-backed demo
data is only available to accounts marked by the Function allowlist and
is stored per developer shop without cloud synchronization.

## Suggested order of next steps

1. **Two-phone drill** (finding F2) — the only test that proves the
   headline promise in the real world.
2. **Compress phone backups + trim daily retention** (F1).
3. **Flush-before-cursor fix + product-edit timestamp guard** (F5, F6).
4. **Big-data speed measurement** (F3); decide on SQLite from evidence.
5. **Trim cloud daily retention to 7 days + restore-list paging**
   (F4, F8).

## Technical appendix (for the developer)

- **Stack verified:** Flutter analyze clean; 32/32 `flutter test`;
  `tsc --noEmit` clean; Node syntax checks pass for all scripts.
- **Live state:** Neon Function Deployment 14 active (nodejs24);
  `/health` OK; `/admin/sync-health`, `/events`, `/snapshot*` correctly
  401 unauthenticated; `dukenyi-backups` bucket private; latest dump
  decrypts (app_users 4, shop_snapshots 1, versions 0, events 0 at dump
  time — no signed-in app sync has run against the dev DB yet).
- **Free-tier guardrails in place:** snapshot pushes throttled to
  6-hourly (manual bypass), events pruned 90 days after snapshot
  roll-in with gap-triggered re-bootstrap, snapshot hash stored on the
  pointer row, GFS retention on versions and dumps.
- **Known pre-existing issues (not caused by this work):** Android
  Gradle Plugin 9.1.0 < Flutter minimum 9.1.1 (use
  `--android-skip-build-dependency-validation` or bump AGP); working
  tree contains pre-existing uncommitted changes in admin/auth/summary
  screens that were not part of this review.
- **Key custody outstanding:** `BACKUP_ENCRYPTION_KEY` exists only in
  `.env.local`. Copy it to a password manager now.
