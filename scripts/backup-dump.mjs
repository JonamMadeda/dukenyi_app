// Creates an encrypted off-database dump of the Dukenyi tables and
// uploads it to the private `dukenyi-backups` Neon Object Storage bucket,
// then prunes older dumps with the standard retention policy.
//
//   npm run backup:dump
//   node --env-file=.env.local scripts/backup-dump.mjs
//
// Requires DATABASE_URL_UNPOOLED, AWS_* storage credentials (pulled into
// .env.local by `neon deploy`), and BACKUP_ENCRYPTION_KEY in .env.local.
// Schedule weekly with Windows Task Scheduler / cron.
import { createHash } from "node:crypto";
import { DeleteObjectCommand, PutObjectCommand } from "@aws-sdk/client-s3";
import pg from "pg";
import {
  BUCKET,
  TABLES,
  dumpKeyFor,
  encryptDump,
  encryptionKey,
  createS3Client,
  listDumpKeys,
  selectDumpsToDelete,
} from "./dump-lib.mjs";

encryptionKey(); // Fail fast on a missing/mis-sized key, before connecting.
const connectionString =
  process.env.DATABASE_URL_UNPOOLED || process.env.DATABASE_URL;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

const ORDER = {
  app_users: "user_id",
  shop_snapshots: "shop_id",
  shop_snapshot_versions: "created_at, id",
  shop_events: "seq",
};

const client = new pg.Client({ connectionString });
await client.connect();
let payload;
try {
  // Read all tables in one REPEATABLE READ snapshot so snapshots, versions,
  // and events remain mutually consistent even during live writes.
  await client.query("begin isolation level repeatable read read only");
  const tables = {};
  for (const table of TABLES) {
    const { rows } = await client.query(
      `select * from public.${table} order by ${ORDER[table] ?? "1"}`,
    );
    tables[table] = rows;
    console.log(`${table}: ${rows.length} rows`);
  }
  await client.query("commit");
  payload = {
    format: "dukenyi-dump",
    version: 1,
    createdAt: new Date().toISOString(),
    branch: process.env.NEON_BRANCH ?? null,
    tables,
  };
} catch (error) {
  await client.query("rollback").catch(() => {});
  throw error;
} finally {
  await client.end();
}

const plain = Buffer.from(JSON.stringify(payload), "utf8");
const sha256 = createHash("sha256").update(plain).digest("hex");
const encrypted = encryptDump(plain);
const key = dumpKeyFor(new Date());

const s3 = createS3Client();
await s3.send(
  new PutObjectCommand({
    Bucket: BUCKET,
    Key: key,
    Body: encrypted,
    ContentType: "application/octet-stream",
    Metadata: { sha256, format: "dukenyi-dump-v1" },
  }),
);
console.log(`uploaded s3://${BUCKET}/${key}`);
console.log(`encrypted bytes: ${encrypted.length}, plaintext sha256: ${sha256}`);

const existing = await listDumpKeys(s3);
const toDelete = selectDumpsToDelete(existing);
for (const oldKey of toDelete) {
  await s3.send(new DeleteObjectCommand({ Bucket: BUCKET, Key: oldKey }));
  console.log(`pruned ${oldKey}`);
}
console.log(
  `done: ${existing.length} dump(s) listed, ${toDelete.length} pruned, ${existing.length - toDelete.length} kept`,
);
