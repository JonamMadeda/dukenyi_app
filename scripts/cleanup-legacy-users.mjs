import pg from "pg";

// Removes legacy @nerea.shop app profiles (and their snapshots) after the
// Dukenyi rebrand. Neon Auth users themselves are left in place but have
// no app_users profile, so the app/Function deny them (403 no_profile);
// delete them in the Neon Console (Auth > Users) for a full cleanup.
const connectionString = process.env.DATABASE_URL_UNPOOLED;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

const client = new pg.Client({ connectionString });
await client.connect();
try {
  const legacy = await client.query(
    "select user_id, email from public.app_users where email like '%@nerea.shop'",
  );
  console.log("legacy app_users:", JSON.stringify(legacy.rows));
  for (const row of legacy.rows) {
    const snap = await client.query(
      "delete from public.shop_snapshots where updated_by = $1", [row.user_id]);
    console.log(`deleted ${snap.rowCount} snapshot(s) for ${row.email}`);
  }
  const del = await client.query(
    "delete from public.app_users where email like '%@nerea.shop'");
  console.log(`deleted app_users rows: ${del.rowCount}`);
} finally {
  await client.end();
}
