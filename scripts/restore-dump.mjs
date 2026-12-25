// Restores (or verifies) a Dukenyi dump from the backups bucket.
//
// Verify-only (default): downloads and decrypts the newest dump and
// prints its contents summary. Makes NO database changes.
//
//   npm run backup:check
//   node --env-file=.env.local scripts/restore-dump.mjs
//
// Apply: also requires CONFIRM_RESTORE_DUMP=YES and rewrites the
// app_users / shop_snapshots / shop_snapshot_versions / shop_events
// tables in ONE transaction. Take a Neon snapshot first:
//   neon snapshots create --name pre-restore-<date>
//
//   CONFIRM_RESTORE_DUMP=YES node --env-file=.env.local \
//     scripts/restore-dump.mjs --key dumps/<key>.dnk --apply
import { createHash } from "node:crypto";
import { GetObjectCommand } from "@aws-sdk/client-s3";
import pg from "pg";
import {
  BUCKET,
  TABLES,
  createS3Client,
  decryptDump,
  dumpKeyDate,
  encryptionKey,
  listDumpKeys,
} from "./dump-lib.mjs";

encryptionKey();
const args = process.argv.slice(2);
const keyArg = args.includes("--key") ? args[args.indexOf("--key") + 1] : null;
const apply = args.includes("--apply");

const s3 = createS3Client();
let key = keyArg;
if (!key) {
  const keys = (await listDumpKeys(s3))
    .map((k) => ({ k, d: dumpKeyDate(k) }))
    .filter((x) => x.d)
    .sort((a, b) => b.d - a.d);
  if (keys.length === 0) {
    console.error("No dumps found in the backups bucket.");
    process.exit(1);
  }
  key = keys[0].k;
}
console.log(`dump: s3://${BUCKET}/${key}`);

const res = await s3.send(new GetObjectCommand({ Bucket: BUCKET, Key: key }));
const encrypted = Buffer.from(await res.Body.transformToByteArray());
const plainBytes = decryptDump(encrypted);
const expectedSha256 = res.Metadata?.sha256;
if (expectedSha256) {
  const actualSha256 = createHash("sha256").update(plainBytes).digest("hex");
  if (actualSha256 !== expectedSha256) {
    console.error("Dump SHA-256 metadata mismatch; refusing to continue.");
    process.exit(1);
  }
}
const payload = JSON.parse(plainBytes.toString("utf8"));
if (payload.format !== "dukenyi-dump") {
  console.error("Unexpected dump format; refusing to continue.");
  process.exit(1);
}
console.log(`dumped at: ${payload.createdAt} (branch: ${payload.branch ?? "?"})`);
for (const table of TABLES) {
  console.log(`  ${table}: ${(payload.tables[table] ?? []).length} rows`);
}

if (!apply) {
  const dumpedAt = dumpKeyDate(key);
  if (dumpedAt && Date.now() - dumpedAt.getTime() > 10 * 86_400_000) {
    console.log(
      `WARNING: newest dump is ${Math.floor((Date.now() - dumpedAt.getTime()) / 86_400_000)} days old. ` +
        "Check the weekly DukenyiWeeklyBackup task and %LOCALAPPDATA%\\Dukenyi\\backup-dump.log.",
    );
  }
  console.log("VERIFY OK: dump decrypts and parses. No changes made.");
  process.exit(0);
}

if (process.env.CONFIRM_RESTORE_DUMP !== "YES") {
  console.error(
    "Refusing to apply: set CONFIRM_RESTORE_DUMP=YES (and take a Neon snapshot first).",
  );
  process.exit(1);
}
const connectionString =
  process.env.DATABASE_URL_UNPOOLED || process.env.DATABASE_URL;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

const client = new pg.Client({ connectionString });
await client.connect();
try {
  await client.query("begin");
  await client.query(
    `truncate public.shop_events, public.shop_snapshot_versions,
       public.shop_snapshots, public.app_users cascade`,
  );
  for (const table of TABLES) {
    let rows = payload.tables[table] ?? [];
    if (table === "shop_events") {
      // seq is GENERATED ALWAYS: exclude it and insert in seq order so
      // the new sequence preserves the original ordering.
      rows = [...rows].sort((a, b) => Number(a.seq ?? 0) - Number(b.seq ?? 0));
    }
    for (const row of rows) {
      const columns = Object.keys(row).filter(
        (c) => !(table === "shop_events" && c === "seq"),
      );
      const values = columns.map((c) => {
        const v = row[c];
        return v !== null && typeof v === "object" ? JSON.stringify(v) : v;
      });
      const placeholders = columns.map((_, i) => `$${i + 1}`).join(", ");
      await client.query(
        `insert into public.${table} (${columns.join(", ")}) values (${placeholders})`,
        values,
      );
    }
    console.log(`restored ${table}: ${rows.length} rows`);
  }
  await client.query("commit");
  console.log("RESTORE COMPLETE");
} catch (error) {
  await client.query("rollback").catch(() => {});
  console.error("Restore failed, rolled back:", error.message);
  process.exit(1);
} finally {
  await client.end();
}
