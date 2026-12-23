import { readFile } from "node:fs/promises";
import { createHash, randomUUID } from "node:crypto";
import pg from "pg";

// Generates one year of realistic shop trading (deterministic seed),
// clears dummy/test data, and loads the data into Neon Postgres both as
// normalized tables (products/sales/…) and as the app ShopSnapshot JSON
// (shop_snapshots row for the dev owner's shop, pulled by the Flutter
// app on sign-in -- see lib/main.dart). Accounts in app_users are kept.
//
// The catalog mirrors the app's electronics demo seed
// (lib/repositories/seed/electronics_products.dart) -- keep them in sync.
// The snapshot is published as a NEW GENERATION (version row + pointer
// generation/hash bump, old shop events superseded) so signed-in devices
// adopt it by whole-shop replacement at their next sync instead of
// union-merging it with whatever they already hold.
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
// Ported from lib/repositories/seed/electronics_products.dart (name/buy/
// sell/qty/threshold/target); weight/targetMult are derived for the
// simulation (popular small accessories sell more often).
const catalog = [
  ["electronics-001", "Smartphone 64GB", 11200, 13900, 4, 2, 1, 4],
  ["electronics-002", "Smartphone 128GB", 16800, 20500, 2, 3, 1, 3.5],
  ["electronics-003", "Android tablet 8-inch", 9800, 12400, 0, 2, 1, 3],
  ["electronics-004", "LTE mobile hotspot", 4200, 5600, 7, 2, 1, 4],
  ["electronics-005", "Feature phone dual SIM", 1250, 1750, 14, 4, 1, 4],
  ["electronics-006", "Smartwatch basic", 2450, 3300, 1, 2, 1, 4],
  ["electronics-007", "Android tablet 10-inch", 14800, 18400, 0, 2, 1, 3],
  ["electronics-008", "Refurbished smartphone 64GB", 7800, 9900, 3, 2, 1, 4],
  ["electronics-009", "E-reader 6-inch", 9200, 11600, 5, 1, 1, 4],
  ["electronics-010", "Kids learning tablet", 6200, 7900, 2, 2, 1, 3],
  ["electronics-011", "Smartphone screen protector", 180, 350, 28, 8, 2, 4],
  ["electronics-012", "Universal phone case", 260, 500, 35, 10, 2, 4],
  ["electronics-013", "USB-C wall charger 20W", 620, 950, 9, 8, 3, 4],
  ["electronics-014", "USB-C wall charger 33W", 980, 1450, 3, 5, 2, 4],
  ["electronics-015", "USB-A wall charger", 380, 650, 16, 6, 2, 4],
  ["electronics-016", "USB-C cable 1m", 180, 350, 24, 10, 3, 4],
  ["electronics-017", "USB-C cable 2m", 260, 450, 8, 6, 2, 4],
  ["electronics-018", "Lightning cable 1m", 320, 550, 2, 5, 2, 4],
  ["electronics-019", "Micro-USB cable 1m", 150, 280, 0, 8, 2, 4],
  ["electronics-020", "3-in-1 charging cable", 300, 520, 12, 6, 2, 4],
  ["electronics-021", "Power bank 10000mAh", 1250, 1850, 7, 5, 3, 4],
  ["electronics-022", "Power bank 20000mAh", 2250, 3150, 2, 4, 2, 4],
  ["electronics-023", "Wireless charging pad", 780, 1200, 5, 3, 2, 4],
  ["electronics-024", "Car phone charger", 420, 700, 11, 5, 2, 4],
  ["electronics-025", "Bluetooth selfie remote", 250, 450, 0, 3, 2, 4],
  ["electronics-026", "Phone holder adjustable", 350, 600, 13, 5, 2, 4],
  ["electronics-027", "Wired earphones with mic", 280, 480, 17, 8, 3, 4],
  ["electronics-028", "USB-C earphones", 420, 700, 6, 5, 2, 4],
  ["electronics-029", "Laptop 8GB 256GB SSD", 36500, 42900, 3, 2, 1, 3],
  ["electronics-030", "Laptop 8GB 512GB SSD", 42800, 49900, 1, 2, 1, 3],
  ["electronics-031", "Laptop 16GB 512GB SSD", 58900, 67900, 0, 1, 1, 4],
  ["electronics-032", "Refurbished laptop 8GB", 24800, 29900, 2, 2, 1, 3],
  ["electronics-033", "Wireless mouse", 520, 850, 12, 6, 3, 4],
  ["electronics-034", "USB wired mouse", 280, 480, 18, 8, 1, 4],
  ["electronics-035", "Wireless keyboard", 950, 1450, 4, 4, 1, 4],
  ["electronics-036", "USB wired keyboard", 620, 950, 7, 4, 1, 4],
  ["electronics-037", "Laptop sleeve 14-inch", 680, 1050, 6, 3, 1, 4],
  ["electronics-038", "Laptop sleeve 15-inch", 780, 1200, 2, 3, 1, 4],
  ["electronics-039", "USB flash drive 32GB", 420, 700, 15, 6, 3, 4],
  ["electronics-040", "USB flash drive 64GB", 650, 980, 8, 5, 1, 4],
  ["electronics-041", "Portable SSD 512GB", 5200, 6500, 1, 2, 1, 3],
  ["electronics-042", "Memory card 64GB", 520, 850, 0, 5, 1, 4],
  ["electronics-043", "Bluetooth speaker compact", 1450, 2200, 8, 4, 3, 4],
  ["electronics-044", "Bluetooth speaker large", 3400, 4600, 3, 3, 2, 4],
  ["electronics-045", "Bluetooth headphones", 1850, 2750, 5, 4, 2, 4],
  ["electronics-046", "Wired over-ear headphones", 1100, 1650, 7, 4, 2, 4],
  ["electronics-047", "Wireless earbuds basic", 1250, 1950, 9, 5, 3, 4],
  ["electronics-048", "Wireless earbuds premium", 2850, 3900, 2, 3, 2, 4],
  ["electronics-049", "FM radio rechargeable", 950, 1450, 4, 3, 2, 4],
  ["electronics-050", "Portable voice recorder", 2100, 2900, 0, 2, 2, 4],
  ["electronics-051", "HDMI cable 2m", 320, 550, 11, 5, 2, 4],
  ["electronics-052", "HDMI cable 5m", 680, 1050, 3, 3, 2, 4],
  ["electronics-053", "Surge protector 4-way", 950, 1450, 6, 4, 2, 4],
  ["electronics-054", "Surge protector 6-way", 1450, 2050, 2, 3, 2, 4],
  ["electronics-055", "Extension cable 5m", 780, 1200, 8, 4, 2, 4],
  ["electronics-056", "Extension cable 10m", 1350, 1950, 1, 3, 3, 4],
  ["electronics-057", "Rechargeable LED bulb", 380, 650, 14, 6, 2, 4],
  ["electronics-058", "LED desk lamp USB", 980, 1450, 4, 3, 2, 4],
  ["electronics-059", "Wi-Fi router N300", 1850, 2650, 3, 3, 3, 4],
  ["electronics-060", "Wi-Fi router AC1200", 3450, 4600, 1, 2, 2, 4],
  ["electronics-061", "Ethernet cable 5m", 280, 480, 8, 4, 1, 4],
  ["electronics-062", "USB Wi-Fi adapter", 620, 950, 0, 3, 1, 4],
  ["electronics-063", "Indoor security camera", 2850, 3900, 2, 2, 1, 4],
  ["electronics-064", "Digital TV receiver", 1450, 2150, 5, 3, 1, 4],
  ["electronics-065", "TV remote universal", 420, 700, 10, 4, 1, 4],
  ["electronics-066", "HDMI streaming adapter", 1850, 2650, 3, 3, 3, 4],
  ["electronics-067", "LED television 32-inch", 16800, 19900, 1, 1, 1, 4],
  ["electronics-068", "LED television 43-inch", 28500, 32900, 0, 1, 1, 3],
  ["electronics-069", "Electric kettle 1.7L", 1450, 2150, 6, 3, 1, 4],
  ["electronics-070", "Rechargeable table fan", 2850, 3900, 2, 2, 1, 4],
  ["electronics-071", "Digital weighing scale", 980, 1500, 4, 3, 1, 4],
  ["electronics-072", "Game controller wired", 1250, 1850, 7, 3, 1, 4],
  ["electronics-073", "Game controller wireless", 2450, 3400, 2, 3, 1, 4],
  ["electronics-074", "Gaming headset", 1850, 2750, 3, 3, 1, 4],
  ["electronics-075", "Webcam 1080p", 1450, 2150, 4, 3, 1, 4],
  ["electronics-076", "USB-C multiport adapter", 1350, 2050, 1, 3, 1, 4],
];
const perishable = new Set(); // electronics are non-perishable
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
        if (perishable.has(p.id)) qty = ri(1, 3);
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
    // Publish as a new generation (like the Function's snapshot push):
    // version row + pointer generation/hash bump. Without the generation
    // bump, signed-in devices keep their existing data and could even
    // push it back over this snapshot; with it, they adopt this snapshot
    // by whole-shop replacement at their next sync.
    const genRes = await client.query(
      "select generation from public.shop_snapshots where shop_id = $1",
      [owner.shop_id]);
    const newGeneration = (genRes.rows[0]?.generation ?? 0) + 1;
    function canonicalJson(value) {
      if (value === null || typeof value === "number" ||
          typeof value === "string" || typeof value === "boolean") {
        return JSON.stringify(value);
      }
      if (Array.isArray(value)) {
        return `[${value.map(canonicalJson).join(",")}]`;
      }
      if (typeof value === "object") {
        const keys = Object.keys(value).sort();
        return `{${keys.map((k) => `${JSON.stringify(k)}:${canonicalJson(value[k])}`).join(",")}}`;
      }
      return "null";
    }
    const snapshotJson = JSON.stringify(snapshot);
    const dataHash = createHash("sha256").update(canonicalJson(snapshot)).digest("hex");
    const recordCounts = {};
    for (const key of ["products", "sales", "saleReturns", "restocks",
                       "purchaseOrders", "expenses", "adjustments", "closings", "counts"]) {
      recordCounts[key] = Array.isArray(snapshot[key]) ? snapshot[key].length : 0;
    }
    const versionId = `seed-electronics-g${newGeneration}-${randomUUID()}`;
    // Old-generation events are superseded by the new generation; drop
    // the dev shop's so nothing from the previous catalog can replay.
    await client.query(
      "delete from public.shop_events where shop_id = $1", [owner.shop_id]);
    await client.query(
      `insert into public.shop_snapshot_versions
         (id, shop_id, data, data_hash, generation, schema_version,
          record_counts, size_bytes, created_by, device_id)
       values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
      [versionId, owner.shop_id, snapshotJson, dataHash, newGeneration,
       snapshot.version, JSON.stringify(recordCounts),
       Buffer.byteLength(snapshotJson), owner.user_id, null]);
    await client.query(
      `insert into public.shop_snapshots
         (shop_id, data, updated_by, updated_at, generation,
          latest_version_id, event_seq, data_hash)
       values ($1, $2, $3, now(), $4, $5, 0, $6)
       on conflict (shop_id) do update
         set data = excluded.data, updated_by = excluded.updated_by,
             updated_at = now(), generation = excluded.generation,
             latest_version_id = excluded.latest_version_id,
             event_seq = excluded.event_seq, data_hash = excluded.data_hash`,
      [owner.shop_id, snapshotJson, owner.user_id, newGeneration, versionId, dataHash]);
    console.log(`Published electronics snapshot generation ${newGeneration} (${versionId}, hash ${dataHash.slice(0, 12)}...)`);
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
