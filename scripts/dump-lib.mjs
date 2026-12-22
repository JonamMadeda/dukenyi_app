// Shared helpers for the operator dump/restore scripts.
//
// Dump file format (.dnk): magic "DNK1" || IV (12 bytes) || GCM tag
// (16 bytes) || AES-256-GCM ciphertext of the gzipped JSON payload.
// The encryption key lives only in BACKUP_ENCRYPTION_KEY (base64, 32
// bytes) in the operator's .env.local — losing it makes dumps
// unrestorable, so keep a copy in a password manager / offline.
import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";
import { gunzipSync, gzipSync } from "node:zlib";
import {
  ListObjectsV2Command,
  S3Client,
} from "@aws-sdk/client-s3";

export const BUCKET = process.env.BACKUP_BUCKET || "dukenyi-backups";
export const DUMP_PREFIX = "dumps/";

// Tables included in every dump, in restore-safe order.
export const TABLES = [
  "app_users",
  "shop_snapshots",
  "shop_snapshot_versions",
  "shop_events",
];

const MAGIC = Buffer.from("DNK1", "utf8");

export function encryptionKey() {
  const raw = process.env.BACKUP_ENCRYPTION_KEY;
  if (!raw) {
    throw new Error(
      "BACKUP_ENCRYPTION_KEY is not set. Generate one with: " +
        "node -e \"console.log(require('crypto').randomBytes(32).toString('base64'))\" " +
        "and add BACKUP_ENCRYPTION_KEY=<value> to .env.local (store a copy in a password manager).",
    );
  }
  const key = Buffer.from(raw, "base64");
  if (key.length !== 32) {
    throw new Error("BACKUP_ENCRYPTION_KEY must decode to exactly 32 bytes.");
  }
  return key;
}

export function encryptDump(plain) {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", encryptionKey(), iv);
  const ciphertext = Buffer.concat([
    cipher.update(gzipSync(plain)),
    cipher.final(),
  ]);
  return Buffer.concat([MAGIC, iv, cipher.getAuthTag(), ciphertext]);
}

export function decryptDump(bytes) {
  const buf = Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes);
  if (buf.length < 4 + 12 + 16 || !buf.subarray(0, 4).equals(MAGIC)) {
    throw new Error("Not a Dukenyi dump file (bad magic header).");
  }
  const iv = buf.subarray(4, 16);
  const tag = buf.subarray(16, 32);
  const decipher = createDecipheriv("aes-256-gcm", encryptionKey(), iv);
  decipher.setAuthTag(tag);
  return gunzipSync(
    Buffer.concat([decipher.update(buf.subarray(32)), decipher.final()]),
  );
}

export function createS3Client() {
  const accessKeyId = process.env.AWS_ACCESS_KEY_ID;
  const secretAccessKey = process.env.AWS_SECRET_ACCESS_KEY;
  const endpoint = process.env.AWS_ENDPOINT_URL_S3;
  if (!accessKeyId || !secretAccessKey || !endpoint) {
    throw new Error(
      "AWS_* storage credentials are missing. Run `neon deploy --env .env.local` " +
        "once (it declares the dukenyi-backups bucket and pulls the credentials into .env.local).",
    );
  }
  return new S3Client({
    forcePathStyle: true, // Neon Object Storage requires path-style addressing.
    endpoint,
    region: process.env.AWS_REGION || "us-east-2",
    credentials: { accessKeyId, secretAccessKey },
  });
}

export async function listDumpKeys(s3) {
  const keys = [];
  let continuation;
  do {
    const res = await s3.send(
      new ListObjectsV2Command({
        Bucket: BUCKET,
        Prefix: DUMP_PREFIX,
        ContinuationToken: continuation,
      }),
    );
    for (const obj of res.Contents ?? []) keys.push(obj.Key);
    continuation = res.IsTruncated ? res.NextContinuationToken : undefined;
  } while (continuation);
  return keys;
}

const KEY_DATE = /^dumps\/(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})-(\d{3})Z\.dnk$/;

export function dumpKeyDate(key) {
  const m = KEY_DATE.exec(key);
  if (!m) return null;
  return new Date(
    `${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6]}.${m[7]}Z`,
  );
}

export function dumpKeyFor(date) {
  return `${DUMP_PREFIX}${date.toISOString().replace(/[:.]/g, "-")}.dnk`;
}

/** Grandfather-father-son retention for dump keys (same policy as the
 * app's snapshot versions): newest 3 always, all of the last 30 days,
 * newest per week for 12 weeks, per month for 36 months, per year.
 * Returns the keys to delete; unparseable keys are never deleted. */
export function selectDumpsToDelete(keys, now = new Date()) {
  const parsed = [];
  for (const key of keys) {
    const date = dumpKeyDate(key);
    if (date) parsed.push({ key, date });
  }
  parsed.sort((a, b) => b.date - a.date);
  const keep = new Set(parsed.slice(0, 3).map((p) => p.key));
  const day = (d) => d.toISOString().slice(0, 10);
  const month = (d) => d.toISOString().slice(0, 7);
  const weekKey = (d) => {
    const monday = new Date(
      Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() - ((d.getUTCDay() + 6) % 7)),
    );
    return monday.toISOString().slice(0, 10);
  };
  const newestPerBucket = (bucket, withinMs) => {
    const seen = new Set();
    for (const p of parsed) {
      if (now - p.date > withinMs) continue;
      const b = bucket(p.date);
      if (!seen.has(b)) {
        seen.add(b);
        keep.add(p.key);
      }
    }
  };
  const DAY = 86_400_000;
  for (const p of parsed) {
    if (now - p.date <= 30 * DAY) keep.add(p.key);
  }
  newestPerBucket(weekKey, 84 * DAY);
  newestPerBucket(month, 366 * 3 * DAY);
  newestPerBucket((d) => `${d.getUTCFullYear()}`, 366 * 10 * DAY);
  return parsed.filter((p) => !keep.has(p.key)).map((p) => p.key);
}
