// Applies the cloud snapshot retention policy to every shop:
// newest 3 versions always, everything from the last 7 days, newest per
// week for 12 weeks, newest per month for 36 months, newest per year.
// Mirrors pruneSnapshotVersions() in src/index.ts (which also runs after
// every push); run this manually as a safety net:
//   node --env-file=.env.local scripts/prune-snapshot-versions.mjs
import pg from "pg";

const connectionString = process.env.DATABASE_URL_UNPOOLED;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

const client = new pg.Client({ connectionString });
await client.connect();
try {
  const shops = await client.query(
    "select distinct shop_id from public.shop_snapshot_versions order by shop_id",
  );
  for (const { shop_id: shopId } of shops.rows) {
    const sql = `
      delete from public.shop_snapshot_versions v
      where v.shop_id = $1
        and not exists (
          select 1 from (
            (select id from public.shop_snapshot_versions
              where shop_id = $1 order by created_at desc limit 3)
            union
            select id from (
              select distinct on (generation) id, generation
                from public.shop_snapshot_versions
               where shop_id = $1
               order by generation desc, created_at desc
            ) newest_per_generation
            union
            select id from public.shop_snapshot_versions
              where shop_id = $1 and created_at >= now() - interval '7 days'
            union
            select id from (
              select distinct on (date_trunc('week', created_at)) id
                from public.shop_snapshot_versions
               where shop_id = $1 and created_at >= now() - interval '12 weeks'
               order by date_trunc('week', created_at), created_at desc
            ) newest_per_week
            union
            select id from (
              select distinct on (date_trunc('month', created_at)) id
                from public.shop_snapshot_versions
               where shop_id = $1 and created_at >= now() - interval '36 months'
               order by date_trunc('month', created_at), created_at desc
            ) newest_per_month
            union
            select id from (
              select distinct on (date_trunc('year', created_at)) id
                from public.shop_snapshot_versions
               where shop_id = $1 and created_at >= now() - interval '10 years'
               order by date_trunc('year', created_at), created_at desc
            ) newest_per_year
          ) keep_ids where keep_ids.id = v.id
        )`;
    const before = await client.query(
      "select count(*)::int as n from public.shop_snapshot_versions where shop_id = $1",
      [shopId],
    );
    await client.query(sql, [shopId]);
    const after = await client.query(
      "select count(*)::int as n from public.shop_snapshot_versions where shop_id = $1",
      [shopId],
    );
    console.log(`${shopId}: ${before.rows[0].n} -> ${after.rows[0].n} versions kept`);
  }
  if (shops.rows.length === 0) console.log("No snapshot versions to prune.");
} finally {
  await client.end();
}
