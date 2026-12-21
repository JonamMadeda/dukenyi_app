import { readFile } from "node:fs/promises";
import pg from "pg";

// Generates one year of realistic shop trading (deterministic seed),
// clears dummy/test data, and loads the data into Neon Postgres both as
// normalized tables (products/sales/…) and as the app ShopSnapshot JSON
// (shop_snapshots row for the dev owner's shop, pulled by the Flutter
// app on sign-in -- see lib/main.dart). Accounts in app_users are kept.
function mulberry32(seed) {
  let a = seed >>> 0;
  return function () {
    a |= 0; a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const rand = mulberry32(20261221);
const ri = (min, max) => Math.floor(rand() * (max - min + 1)) + min;
const round5 = (v) => Math.max(5, Math.round(v / 5) * 5);
const round100 = (v) => Math.round(v / 100) * 100;
const pad = (n) => String(n).padStart(2, "0");
const fmtLocal = (d) =>
  `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}` +
  `T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
const dayStamp = (d) => `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`;

// id, name, baseBuy, baseSell, sampleQty, threshold, popularity weight, target multiplier
const catalog = [
  ["p0", "Maize Flour 2kg", 125, 155, 24, 5, 2, 9],
  ["p1", "Cooking Oil 1L", 210, 260, 14, 4, 1, 7],
  ["p2", "Sugar 1kg", 105, 130, 18, 5, 2, 8],
  ["p3", "Milk 500ml", 45, 60, 8, 8, 2, 2.2],
  ["p4", "Bread", 48, 65, 12, 4, 2, 2.5],
  ["p5", "Eggs", 14, 20, 45, 10, 2, 2.5],
  ["p6", "Tea Leaves 250g", 110, 140, 9, 3, 1, 6],
  ["p7", "Bar Soap", 65, 85, 4, 5, 1, 7],
  ["p8", "Airtime 50", 48, 50, 30, 5, 1, 8],
  ["p9", "Rice 1kg", 145, 185, 16, 4, 2, 7],
  ["p10", "Salt 1kg", 28, 40, 11, 3, 1, 8],
  ["p11", "Soda 500ml", 45, 60, 6, 6, 1, 4],
  ["p12", "Wheat Flour 2kg", 115, 145, 13, 4, 1, 7],
  ["p13", "Green Grams 1kg", 125, 165, 10, 3, 1, 7],
];
const perishable = new Set(["p3", "p4", "p5"]);
const state = catalog.map(([id, name, buy, sell, sampleQty, threshold, weight, targetMult]) => ({
  id, name, baseBuy: buy, baseSell: sell, markup: sell / buy,
  buy, sell, threshold, weight, targetMult,
  qty: Math.max(sampleQty * 3, threshold * 6),
}));
const totalWeight = state.reduce((s, p) => s + p.weight, 0);
function pickProduct(exclude) {
  let r = rand() * totalWeight;
  for (const p of state) {
    if (exclude.has(p.id)) continue;
    r -= p.weight;
    if (r <= 0) return p;
  }
  return state.find((p) => !exclude.has(p.id));
}

const now = new Date();
const startDay = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 364);
const seasonByMonth = [0.82, 0.95, 1.0, 0.96, 1.0, 1.02, 1.05, 1.08, 1.0, 1.04, 1.12, 1.35];
const weekdayBase = [30, 24, 26, 27, 28, 32, 38]; // Sun..Sat
const hourWeights = [[7, 1], [8, 3], [9, 2], [10, 2], [11, 2], [12, 3], [13, 3], [14, 2], [15, 2], [16, 2], [17, 3], [18, 3], [19, 3], [20, 2]];
const totalHourWeight = hourWeights.reduce((s, [, w]) => s + w, 0);
function pickHour() {
  let r = rand() * totalHourWeight;
  for (const [h, w] of hourWeights) { r -= w; if (r <= 0) return h; }
  return 12;
}

const sales = [], saleItems = [], restocks = [], expenses = [];
const closings = [], counts = [], adjustments = [];
let expenseSeq = 0;
function addExpense(day, hour, category, description, amount, voided = false) {
  expenses.push({
    id: `sim-exp-${++expenseSeq}`, category, description, amount,
    date: new Date(day.getFullYear(), day.getMonth(), day.getDate(), hour, ri(0, 59)),
    voided,
  });
}

for (let offset = 0; offset < 365; offset++) {
  const day = new Date(startDay.getFullYear(), startDay.getMonth(), startDay.getDate() + offset);
  const isToday = offset === 364;
  const isSunday = day.getDay() === 0;
  const closed = isSunday && rand() < 0.12;
  const monthsElapsed = offset / 30;

  // Morning restocks (Mon-Sat deliveries).
  let restockedToday = false;
  if (!closed && day.getDay() !== 0) {
    for (const p of state) {
      const trigger = perishable.has(p.id) ? p.threshold * 2 : Math.ceil(p.threshold * 1.5);
      if (p.qty > trigger) continue;
      const target = Math.ceil(p.threshold * p.targetMult);
      const qty = Math.max(p.threshold, target - p.qty);
      p.buy = round5(p.baseBuy * (1 + 0.004 * monthsElapsed) * (0.95 + rand() * 0.1));
      p.sell = Math.max(p.buy + 5, round5(p.buy * p.markup));
      p.qty += qty;
      restockedToday = true;
      restocks.push({
        id: `sim-restock-${dayStamp(day)}-${p.id}`, productId: p.id, productName: p.name,
        quantity: qty, buyingPrice: p.buy,
        createdAt: new Date(day.getFullYear(), day.getMonth(), day.getDate(), ri(7, 9), ri(0, 59)),
      });
    }
  }

  // Day's sales.
  const daySales = [];
  if (!closed) {
    let count = Math.round(weekdayBase[day.getDay()] * seasonByMonth[day.getMonth()] * (0.7 + rand() * 0.6));
    count = Math.max(4, count);
    for (let i = 0; i < count; i++) {
      const hour = pickHour();
      const minute = ri(0, 59);
      const at = new Date(day.getFullYear(), day.getMonth(), day.getDate(), hour, minute);
      if (isToday && at > now) continue;
      const chosen = new Set();
      const items = [];
      const lineCount = 1 + Math.floor(rand() * rand() * 4); // skew to 1-2 lines
      for (let l = 0; l < lineCount; l++) {
        const p = pickProduct(chosen);
        if (!p) break;
        chosen.add(p.id);
        let qty;
        if (p.id === "p5") qty = ri(1, 6);
        else if (perishable.has(p.id)) qty = ri(1, 3);
        else qty = ri(1, 2) + (rand() < 0.06 ? ri(2, 5) : 0);
        qty = Math.min(qty, p.qty);
        if (qty <= 0) continue;
        p.qty -= qty;
        items.push({
          productId: p.id, productName: p.name, quantity: qty,
          buyingPriceAtSale: p.buy, sellingPriceAtSale: p.sell,
        });
      }
      if (items.length === 0) continue;
      const total = items.reduce((s, it) => s + it.quantity * it.sellingPriceAtSale, 0);
      const profit = items.reduce(
        (s, it) => s + it.quantity * (it.sellingPriceAtSale - it.buyingPriceAtSale), 0);
      const voided = rand() < 0.008;
      const sale = {
        id: `sim-sale-${dayStamp(day)}-${i}`, createdAt: at,
        paymentMethod: rand() < (total >= 500 ? 0.7 : 0.45) ? "mpesa" : "cash",
        role: rand() < 0.75 ? "attendant" : "owner",
        voided, voidedAt: voided ? new Date(at.getTime() + ri(10, 90) * 60000) : null,
        items, total, profit,
      };
      if (voided) for (const it of items) state.find((p) => p.id === it.productId).qty += it.quantity;
      sales.push(sale);
      daySales.push(sale);
      items.forEach((it, idx) => saleItems.push({ saleId: sale.id, lineNo: idx, ...it }));
    }
  }

  // Expenses.
  if (day.getDate() === 1) addExpense(day, 9, "Rent", "Shop rent", round100(18000 + rand() * 2000));
  if (day.getDay() === 1) addExpense(day, 10, "Utilities", "Electricity token", round100(700 + rand() * 800));
  if (day.getDate() === 15) addExpense(day, 11, "Utilities", "Water bill", round100(500 + rand() * 700));
  if (restockedToday && rand() < 0.55) addExpense(day, 12, "Transport", "Stock delivery transport", round100(300 + rand() * 600));
  if (day.getDay() === 3 && rand() < 0.7) addExpense(day, 12, "Supplies", "Packaging bags", round100(200 + rand() * 300));
  if (day.getDate() === 20 && rand() < 0.5) addExpense(day, 16, "Labour", "Casual labour", round100(800 + rand() * 700));
  if (day.getDay() === 5 && rand() < 0.6) addExpense(day, 15, "Airtime", "Airtime and data", round100(200 + rand() * 200));
  if (day.getMonth() === 0 && day.getDate() === 5) addExpense(day, 9, "Licences", "Single business permit", 8000);

  // Daily closing (not for today -- the day is still trading).
  if (!closed && !isToday) {
    let expectedCash = 0, expectedMpesa = 0;
    for (const s of daySales) {
      if (s.voided) continue;
      if (s.paymentMethod === "cash") expectedCash += s.total; else expectedMpesa += s.total;
    }
    const actual = (expected) => {
      const r = rand();
      if (expected === 0 || r < 0.78) return expected;
      if (r < 0.9) return Math.max(0, expected - Math.round(expected * (0.005 + rand() * 0.015)));
      return expected + Math.round(expected * (0.005 + rand() * 0.01));
    };
    closings.push({
      id: `sim-close-${dayStamp(day)}`, day: new Date(day),
      recordedAt: new Date(day.getFullYear(), day.getMonth(), day.getDate(), 21, 30),
      expectedCash, expectedMpesa,
      actualCash: actual(expectedCash), actualMpesa: actual(expectedMpesa),
    });
  }

  // Month-end stock count (full months only).
  const tomorrow = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1);
  if (tomorrow.getDate() === 1 && !isToday) {
    const at = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 20, 0);
    const lines = [];
    for (const p of state) {
      const expected = p.qty;
      let delta = 0;
      const r = rand();
      if (r >= 0.6) delta = (rand() < 0.5 ? -1 : 1) * ri(1, 2);
      if (perishable.has(p.id) && rand() < 0.35) delta -= ri(1, 4);
      const actualQty = Math.max(0, expected + delta);
      lines.push({ productId: p.id, productName: p.name, expected, actual: actualQty });
      if (actualQty !== expected) {
        adjustments.push({
          id: `sim-adj-${dayStamp(day)}-${p.id}`, productId: p.id, productName: p.name,
          delta: actualQty - expected, reason: "Stock count variance", date: at,
        });
        p.qty = actualQty;
      }
    }
    counts.push({ id: `sim-count-${day.getFullYear()}${pad(day.getMonth() + 1)}`, date: at, lines });
  }
}
// Two voided expenses for realism in filters/history.
for (const idx of [3, expenses.length - 5]) {
  if (expenses[idx]) expenses[idx].voided = true;
}

// ---- Load into Neon Postgres -------------------------------------------------
const connectionString = process.env.DATABASE_URL_UNPOOLED;
if (!connectionString) { console.error("DATABASE_URL_UNPOOLED not set"); process.exit(1); }
const client = new pg.Client({ connectionString });
await client.connect();
try {
  const schema = await readFile(new URL("../db/schema.sql", import.meta.url), "utf8");
  await client.query(schema);

  const ownerRes = await client.query(
    "select user_id, shop_id from public.app_users where email = 'owner@dukenyi.shop'");
  if (ownerRes.rows.length === 0) throw new Error("dev owner app_users row not found -- seed accounts first");
  const owner = ownerRes.rows[0];

  // Clear dummy/test data (accounts in app_users are kept).
  const cleared = await client.query(
    "delete from public.shop_snapshots where data->>'source' = 'neon-e2e-test'");
  console.log(`Cleared dummy snapshot rows: ${cleared.rowCount}`);
  await client.query(
    "truncate public.sale_items, public.sales, public.restocks, public.expenses, " +
    "public.daily_closings, public.stock_counts, public.stock_adjustments, public.products cascade");
  console.log("Cleared existing simulation tables.");

  async function insertMany(table, columns, rows) {
    const chunk = 200;
    for (let i = 0; i < rows.length; i += chunk) {
      const part = rows.slice(i, i + chunk);
      const values = [];
      const placeholders = part.map((row) => {
        const ph = row.map((_, c) => `$${values.length + c + 1}`);
        values.push(...row);
        return `(${ph.join(",")})`;
      });
      await client.query(
        `insert into public.${table} (${columns.join(",")}) values ${placeholders.join(",")}`, values);
    }
  }

  await client.query("begin");
  try {
    await insertMany("products",
      ["id", "name", "buying_price", "selling_price", "quantity", "low_stock_threshold"],
      state.map((p) => [p.id, p.name, p.buy, p.sell, p.qty, p.threshold]));
    await insertMany("sales",
      ["id", "shop_id", "created_at", "payment_method", "role", "voided", "voided_at", "total", "profit"],
      sales.map((s) => [s.id, owner.shop_id, s.createdAt, s.paymentMethod, s.role, s.voided, s.voidedAt, s.total, s.profit]));
    await insertMany("sale_items",
      ["sale_id", "line_no", "product_id", "product_name", "quantity", "buying_price_at_sale", "selling_price_at_sale"],
      saleItems.map((it) => [it.saleId, it.lineNo, it.productId, it.productName, it.quantity, it.buyingPriceAtSale, it.sellingPriceAtSale]));
    await insertMany("restocks",
      ["id", "product_id", "product_name", "quantity", "buying_price", "created_at"],
      restocks.map((r) => [r.id, r.productId, r.productName, r.quantity, r.buyingPrice, r.createdAt]));
    await insertMany("expenses",
      ["id", "category", "description", "amount", "expense_date", "voided"],
      expenses.map((e) => [e.id, e.category, e.description, e.amount, e.date, e.voided]));
    await insertMany("daily_closings",
      ["id", "day", "recorded_at", "expected_cash", "expected_mpesa", "actual_cash", "actual_mpesa"],
      closings.map((c) => [c.id, c.day, c.recordedAt, c.expectedCash, c.expectedMpesa, c.actualCash, c.actualMpesa]));
    await insertMany("stock_counts",
      ["id", "counted_at", "lines"],
      counts.map((c) => [c.id, c.date, JSON.stringify(c.lines)]));
    await insertMany("stock_adjustments",
      ["id", "product_id", "product_name", "delta", "reason", "adjusted_at"],
      adjustments.map((a) => [a.id, a.productId, a.productName, a.delta, a.reason, a.date]));

    const snapshot = {
      version: 3,
      source: "year-simulation",
      simulationGeneratedAt: fmtLocal(now),
      products: state.map((p) => ({
        id: p.id, name: p.name, buy: p.buy, sell: p.sell, quantity: p.qty, threshold: p.threshold,
      })),
      sales: sales.map((s) => ({
        id: s.id, shopId: owner.shop_id, date: fmtLocal(s.createdAt),
        payment: s.paymentMethod, role: s.role, voided: s.voided,
        voidedAt: s.voidedAt ? fmtLocal(s.voidedAt) : null,
        items: s.items.map((it) => ({
          productId: it.productId, name: it.productName, quantity: it.quantity,
          buy: it.buyingPriceAtSale, sell: it.sellingPriceAtSale,
        })),
      })),
      restocks: restocks.map((r) => ({
        id: r.id, productId: r.productId, name: r.productName,
        quantity: r.quantity, buy: r.buyingPrice, date: fmtLocal(r.createdAt),
      })),
      expenses: expenses.map((e) => ({
        id: e.id, category: e.category, description: e.description,
        amount: e.amount, date: fmtLocal(e.date), voided: e.voided,
      })),
      adjustments: adjustments.map((a) => ({
        id: a.id, productId: a.productId, name: a.productName,
        delta: a.delta, reason: a.reason, date: fmtLocal(a.date),
      })),
      closings: closings.map((c) => ({
        id: c.id, day: fmtLocal(c.day), date: fmtLocal(c.recordedAt),
        expectedCash: c.expectedCash, expectedMpesa: c.expectedMpesa,
        actualCash: c.actualCash, actualMpesa: c.actualMpesa,
      })),
      counts: counts.map((c) => ({
        id: c.id, date: fmtLocal(c.date),
        lines: c.lines.map((l) => ({
          productId: l.productId, name: l.productName, expected: l.expected, actual: l.actual,
        })),
      })),
    };
    await client.query(
      `insert into public.shop_snapshots (shop_id, data, updated_by, updated_at)
       values ($1, $2, $3, now())
       on conflict (shop_id) do update
         set data = excluded.data, updated_by = excluded.updated_by, updated_at = now()`,
      [owner.shop_id, JSON.stringify(snapshot), owner.user_id]);
    await client.query("commit");
  } catch (error) {
    await client.query("rollback");
    throw error;
  }

  const stats = await client.query(
    `select (select count(*) from public.sales) as sales,
            (select count(*) from public.sale_items) as sale_items,
            (select count(*) from public.restocks) as restocks,
            (select count(*) from public.expenses) as expenses,
            (select count(*) from public.daily_closings) as closings,
            (select count(*) from public.stock_counts) as stock_counts,
            (select min(created_at) from public.sales) as first_sale,
            (select max(created_at) from public.sales) as last_sale,
            (select coalesce(sum(total),0) from public.sales where not voided) as revenue,
            (select coalesce(sum(profit),0) from public.sales where not voided) as profit`);
  console.log("Seeded:", JSON.stringify(stats.rows[0]));
  const monthly = await client.query(
    `select to_char(created_at at time zone 'Africa/Nairobi', 'YYYY-MM') as month,
            count(*)::int as transactions, sum(total)::bigint as revenue, sum(profit)::bigint as profit
     from public.sales where not voided group by 1 order by 1`);
  for (const r of monthly.rows) console.log(`  ${r.month}  tx=${r.transactions}  revenue=KSh ${Number(r.revenue).toLocaleString()}  profit=KSh ${Number(r.profit).toLocaleString()}`);
} finally {
  await client.end();
}
