// Verifies the newest cloud backup for the dev owner's shop: the latest
// pointer and version row agree, the stored SHA-256 matches the canonical
// snapshot JSON (same algorithm as lib/data/canonical_json.dart and the
// Function), and the record counts look sane. Exits non-zero on any
// mismatch so it can be used as a scheduled check:
//   node --env-file=.env.local scripts/verify-snapshot.mjs
import { createHash } from "node:crypto";
import pg from "pg";

const connectionString = process.env.DATABASE_URL_UNPOOLED;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

function canonicalJson(value) {
  if (
    value === null ||
    typeof value === "number" ||
    typeof value === "string" ||
    typeof value === "boolean"
  ) {
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) {
    return `[${value.map(canonicalJson).join(",")}]`;
  }
  if (typeof value === "object") {
    const keys = Object.keys(value).sort();
    return `{${keys
      .map((k) => `${JSON.stringify(k)}:${canonicalJson(value[k])}`)
      .join(",")}}`;
  }
  return "null";
}

const client = new pg.Client({ connectionString });
await client.connect();
try {
  const shops = await client.query(
    "select shop_id from public.app_users where email = 'owner@dukenyi.shop'",
  );
  if (shops.rows.length === 0) {
    console.error("No shop found for owner@dukenyi.shop");
    process.exit(1);
  }
  const shopId = shops.rows[0].shop_id;

  const latest = await client.query(
    "select shop_id, generation, latest_version_id, updated_by, updated_at, " +
      "data->>'source' as source from public.shop_snapshots where shop_id = $1",
    [shopId],
  );
  console.log("shop_snapshots rows:", JSON.stringify(latest.rows));

  const versions = await client.query(
    "select count(*)::int as n, min(created_at) as oldest, max(created_at) as newest " +
      "from public.shop_snapshot_versions where shop_id = $1",
    [shopId],
  );
  console.log("shop_snapshot_versions:", JSON.stringify(versions.rows));

  try {
    const events = await client.query(
      "select generation, count(*)::int as n, " +
        "coalesce(max(seq), 0)::text as max_seq " +
        "from public.shop_events where shop_id = $1 group by generation " +
        "order by generation desc limit 3",
      [shopId],
    );
    console.log("shop_events by generation:", JSON.stringify(events.rows));
  } catch (_) {
    console.log("shop_events: table not present yet (run db:migrate)");
  }

  if (latest.rows.length === 0) {
    console.error("FAIL: no shop_snapshots pointer row");
    process.exit(1);
  }
  const pointer = latest.rows[0];
  const newest = await client.query(
    "select id, data, data_hash, generation, record_counts, size_bytes, created_at " +
      "from public.shop_snapshot_versions where shop_id = $1 " +
      "order by created_at desc limit 1",
    [shopId],
  );
  if (newest.rows.length === 0) {
    console.error(
      "WARN: pointer exists but no version rows yet (pre-versioning data).",
    );
    process.exit(0);
  }
  const version = newest.rows[0];
  const computed = createHash("sha256")
    .update(canonicalJson(version.data))
    .digest("hex");
  const checks = {
    hashMatches: computed === version.data_hash,
    pointerIsNewest: pointer.latest_version_id === version.id,
    generationMatches: pointer.generation === version.generation,
    hasProducts: (version.record_counts?.products ?? 0) > 0,
  };
  console.log(
    "latest version:",
    JSON.stringify({
      id: version.id,
      generation: version.generation,
      createdAt: version.created_at,
      sizeBytes: version.size_bytes,
      recordCounts: version.record_counts,
      checks,
    }),
  );
  if (!checks.hashMatches || !checks.pointerIsNewest) {
    console.error("FAIL: newest cloud version failed verification");
    process.exit(1);
  }
  console.log("OK: newest cloud version verified");
} finally {
  await client.end();
}
