import pg from "pg";

const connectionString = process.env.DATABASE_URL_UNPOOLED;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

const client = new pg.Client({ connectionString });
await client.connect();
try {
  const { rows } = await client.query(
    "select shop_id, updated_by, updated_at, data->>'source' as source " +
      "from public.shop_snapshots where shop_id = " +
      "(select shop_id from public.app_users where email = 'owner@dukenyi.shop')",
  );
  console.log("shop_snapshots rows:", JSON.stringify(rows));
} finally {
  await client.end();
}
