import { readFile } from "node:fs/promises";
import pg from "pg";

const connectionString = process.env.DATABASE_URL_UNPOOLED;
if (!connectionString) {
  console.error("DATABASE_URL_UNPOOLED is not set (run from .env.local).");
  process.exit(1);
}

const sql = await readFile(new URL("../db/schema.sql", import.meta.url), "utf8");
const client = new pg.Client({ connectionString });
await client.connect();
try {
  await client.query(sql);
  const { rows } = await client.query(
    "select column_name, data_type from information_schema.columns " +
      "where table_schema = 'public' and table_name = 'shop_snapshots' order by ordinal_position",
  );
  console.log("shop_snapshots columns:", rows.map((r) => `${r.column_name}:${r.data_type}`).join(", "));
} finally {
  await client.end();
}
