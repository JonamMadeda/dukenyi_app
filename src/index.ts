import { attachDatabasePool } from "@neon/functions";
import { createHash, randomUUID } from "node:crypto";
import { gunzipSync } from "node:zlib";
import { createRemoteJWKSet, jwtVerify } from "jose";
import { Pool } from "pg";

// Dukenyi API on Neon Functions (see neon.ts: functions.api).
// The Flutter app is offline-first; this Function is the server-side
// companion that (a) proves Postgres connectivity and (b) stores the
// latest shop snapshot, authenticated with Neon Auth JWTs.
// DATABASE_URL / NEON_AUTH_* are injected by Neon at runtime -- never
// expose them to the client; the Flutter app only sees this Function's
// public URL and short-lived user tokens.
const pool = new Pool({ connectionString: process.env.DATABASE_URL, max: 5 });
attachDatabasePool(pool);

let jwks: ReturnType<typeof createRemoteJWKSet> | undefined;
function getJwks() {
  const url = process.env.NEON_AUTH_JWKS_URL;
  if (!url) throw new HttpError(500, "auth_not_configured");
  jwks ??= createRemoteJWKSet(new URL(url));
  return jwks;
}

class HttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

function corsHeaders(request: Request): Record<string, string> {
  const origin = request.headers.get("origin");
  const headers: Record<string, string> = {
    Vary: "Origin",
    "Access-Control-Allow-Methods": "GET, POST, PATCH, DELETE, OPTIONS",
    "Access-Control-Allow-Headers": "Authorization, Content-Type",
  };
  if (!origin || origin === "null") {
    headers["Access-Control-Allow-Origin"] = "*";
  } else if (/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)) {
    // Flutter web dev/preview origins. Add the production origin here.
    headers["Access-Control-Allow-Origin"] = origin;
    headers["Access-Control-Allow-Credentials"] = "true";
  }
  return headers;
}

function jsonResponse(request: Request, body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...corsHeaders(request) },
  });
}

// Verifies a Neon Auth (Managed Better Auth) JWT against the branch JWKS.
// Returns the authenticated user's id (JWT `sub`).
async function requireUserId(request: Request): Promise<string> {
  const auth = request.headers.get("authorization");
  if (!auth?.toLowerCase().startsWith("bearer ")) {
    throw new HttpError(401, "unauthorized");
  }
  const baseUrl = process.env.NEON_AUTH_BASE_URL;
  if (!baseUrl) throw new HttpError(500, "auth_not_configured");
  try {
    const { payload } = await jwtVerify(auth.slice(7), getJwks(), {
      issuer: new URL(baseUrl).origin,
    });
    if (!payload.sub) throw new HttpError(401, "unauthorized");
    return payload.sub;
  } catch (error) {
    if (error instanceof HttpError) throw error;
    throw new HttpError(401, "unauthorized");
  }
}

type Profile = {
  userId: string;
  email: string;
  displayName: string | null;
  role: string;
  shopId: string;
  isDeveloper: boolean;
  status: string;
  mustChangePassword: boolean;
  createdBy: string | null;
  createdAt: unknown;
};

function profileRow(r: Record<string, unknown>): Profile {
  return {
    userId: r.user_id as string,
    email: r.email as string,
    displayName: (r.display_name as string | null) ?? null,
    role: r.role as string,
    shopId: r.shop_id as string,
    isDeveloper: false,
    status: (r.status as string | null) ?? "active",
    mustChangePassword: r.must_change_password === true,
    createdBy: (r.created_by as string | null) ?? null,
    createdAt: r.created_at,
  };
}

function demoAccountAllowlist(): Set<string> {
  return new Set(
    (process.env.DEMO_ACCOUNT_ALLOWLIST ?? process.env.OWNER_ALLOWLIST ?? "")
      .split(",")
      .map((entry) => entry.trim().toLowerCase())
      .filter(Boolean),
  );
}

async function getProfile(userId: string): Promise<Profile | null> {
  const { rows } = await pool.query(
    "select user_id, email, display_name, role, shop_id, status, must_change_password, created_by, created_at " +
      "from public.app_users where user_id = $1",
    [userId],
  );
  if (rows.length === 0) return null;
  const profile = profileRow(rows[0] as Record<string, unknown>);
  const demoAccounts = demoAccountAllowlist();
  if (
    profile.role === "owner" &&
    demoAccounts.has(profile.email.trim().toLowerCase())
  ) {
    profile.isDeveloper = true;
  } else if (profile.role === "attendant" && profile.createdBy) {
    const owner = await pool.query(
      "select email from public.app_users " +
        "where user_id = $1 and shop_id = $2 and role = 'owner' limit 1",
      [profile.createdBy, profile.shopId],
    );
    profile.isDeveloper = demoAccounts.has(
      String(owner.rows[0]?.email ?? "").trim().toLowerCase(),
    );
  }
  return profile;
}

// Authenticated caller plus their app profile. A Neon Auth user without an
// app_users row has no shop access (403 no_profile).
async function requireProfile(
  request: Request,
): Promise<{ userId: string; profile: Profile }> {
  const userId = await requireUserId(request);
  const profile = await getProfile(userId);
  if (!profile) throw new HttpError(403, "no_profile");
  if (profile.status === "suspended") {
    throw new HttpError(403, "account_suspended");
  }
  return { userId, profile };
}

// Platform admin caller (single ADMIN_EMAIL account). Admins manage
// owners/attendants across all shops and see platform-wide overview.
async function requireAdmin(
  request: Request,
): Promise<{ userId: string; profile: Profile }> {
  const { userId, profile } = await requireProfile(request);
  if (profile.role !== "admin") throw new HttpError(403, "admin_only");
  return { userId, profile };
}

// Best-effort security audit trail (auth_audit_log). Metadata must never
// contain passwords or other secrets -- roles/changed-field names only.
// A failed audit insert is logged but never fails the audited action.
async function audit(
  action: string,
  actorId: string | null,
  targetId?: string | null,
  metadata?: Record<string, unknown>,
): Promise<void> {
  try {
    await pool.query(
      "insert into public.auth_audit_log (actor_id, target_id, action, metadata) " +
        "values ($1, $2, $3, $4)",
      [actorId, targetId ?? null, action, JSON.stringify(metadata ?? {})],
    );
  } catch (error) {
    console.error("audit log insert failed", action, error);
  }
}

function clientIp(request: Request): string {
  const forwarded = request.headers.get("x-forwarded-for") ?? "";
  return (
    forwarded.split(",")[0].trim() ||
    request.headers.get("cf-connecting-ip") ||
    "unknown"
  );
}

// DB-backed fixed-window rate limit (stateless Functions cannot share
// in-memory counters). Throws 429 once `limit` attempts in the current
// window are exceeded; old windows are pruned opportunistically.
async function enforceRateLimit(
  key: string,
  limit: number,
  windowMs: number,
): Promise<void> {
  const windowStart = new Date(Math.floor(Date.now() / windowMs) * windowMs);
  const { rows } = await pool.query<{ attempts: number }>(
    "insert into public.rate_limits (key, window_start, attempts) values ($1, $2, 1) " +
      "on conflict (key, window_start) do update " +
      "set attempts = public.rate_limits.attempts + 1 returning attempts",
    [key, windowStart],
  );
  if (Number(rows[0].attempts) > limit) {
    throw new HttpError(429, "rate_limited");
  }
  try {
    await pool.query(
      "delete from public.rate_limits where window_start < $1",
      [new Date(Date.now() - 24 * 60 * 60 * 1000)],
    );
  } catch {
    // Pruning is housekeeping only.
  }
}

async function parseJson(request: Request): Promise<Record<string, unknown>> {
  try {
    return (await request.json()) as Record<string, unknown>;
  } catch {
    throw new HttpError(400, "invalid_json");
  }
}

// --- Shop snapshot versions (append-only cloud backup) ---
// Every push stores a new immutable row in shop_snapshot_versions; the
// shop_snapshots row is only a pointer to the latest version. A bad or
// empty push therefore never destroys the previous good copy, and older
// versions stay restorable under the retention policy in
// pruneSnapshotVersions (all of the last 7 days, newest per week for
// 12 weeks, per month for 36 months, per year, newest 3 always).

const MAX_SNAPSHOT_BYTES = 25_000_000;
const MAX_GZIP_BASE64_CHARS = 15_000_000;

/** Deterministic JSON encoding — must match `canonicalJsonEncode` in
 * `lib/data/canonical_json.dart` (sorted keys, recursive). */
function canonicalJson(value: unknown): string {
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
    const record = value as Record<string, unknown>;
    const keys = Object.keys(record).sort();
    return `{${keys
      .map((k) => `${JSON.stringify(k)}:${canonicalJson(record[k])}`)
      .join(",")}}`;
  }
  return "null";
}

function shopDataHash(data: unknown): string {
  return createHash("sha256").update(canonicalJson(data)).digest("hex");
}

function snapshotCounts(
  data: Record<string, unknown>,
): Record<string, number> {
  const keys = [
    "products",
    "sales",
    "saleReturns",
    "restocks",
    "purchaseOrders",
    "expenses",
    "adjustments",
    "closings",
    "counts",
    "handovers",
    "returnRequests",
    "messages",
  ];
  const counts: Record<string, number> = {};
  for (const key of keys) {
    counts[key] = Array.isArray(data[key]) ? (data[key] as unknown[]).length : 0;
  }
  return counts;
}

/** Structural validation mirroring the limits the Flutter client enforces
 * on restore. Rejects oversized payloads, missing collections, and
 * rows without a usable string id before anything is stored. */
function validateSnapshotData(data: Record<string, unknown>): {
  version: number;
  counts: Record<string, number>;
} {
  const size = new TextEncoder().encode(JSON.stringify(data)).length;
  if (size > MAX_SNAPSHOT_BYTES) {
    throw new HttpError(413, "snapshot_too_large");
  }
  const version = data.version;
  if (version !== 1 && version !== 2 && version !== 3 && version !== 4) {
    throw new HttpError(400, "invalid_snapshot");
  }
  const required = ["products", "sales", "restocks"];
  if (version >= 2) required.push("expenses");
  if (version >= 4) required.push("saleReturns");
  for (const key of required) {
    if (!Array.isArray(data[key])) {
      throw new HttpError(400, "invalid_snapshot");
    }
  }
  const limits: Record<string, number> = {
    products: 100_000,
    sales: 1_000_000,
    saleReturns: 1_000_000,
    restocks: 1_000_000,
    purchaseOrders: 100_000,
    expenses: 1_000_000,
    adjustments: 1_000_000,
    closings: 100_000,
    counts: 100_000,
    handovers: 100_000,
    returnRequests: 100_000,
    messages: 100_000,
  };
  for (const key of Object.keys(limits)) {
    const rows = data[key];
    if (rows === undefined) continue;
    if (!Array.isArray(rows) || rows.length > limits[key]) {
      throw new HttpError(400, "invalid_snapshot");
    }
  }
  for (const key of [
    "products",
    "sales",
    "saleReturns",
    "restocks",
    "purchaseOrders",
    "expenses",
    "handovers",
    "returnRequests",
    "messages",
  ]) {
    const rows = data[key];
    if (!Array.isArray(rows)) continue;
    const seen = new Set<string>();
    for (const row of rows as Record<string, unknown>[]) {
      if (
        typeof row !== "object" ||
        row === null ||
        typeof row.id !== "string" ||
        row.id.length === 0 ||
        seen.has(row.id)
      ) {
        throw new HttpError(400, "invalid_snapshot");
      }
      seen.add(row.id);
    }
  }
  return { version, counts: snapshotCounts(data) };
}

// --- Attendant-tier data protection -----------------------------------
// Attendant devices replicate via events day-to-day and pull snapshots
// only to bootstrap. Cost/profit fields are zeroed on the way out to an
// attendant, and stamped/canonicalized from the stored snapshot on the
// way in, so a redacted device can never overwrite canonical values.
// Owners (and the admin overview) are unaffected.

type RowMap = Record<string, unknown>;

function asRows(value: unknown): RowMap[] {
  return Array.isArray(value) ? (value as RowMap[]) : [];
}

function zeroSaleItemCosts(row: RowMap): void {
  for (const item of asRows(row.items)) item.buy = 0;
}

function redactSnapshotForAttendant(original: unknown): unknown {
  const data = JSON.parse(
    JSON.stringify(original ?? {}),
  ) as Record<string, unknown>;
  for (const p of asRows(data.products)) p.buy = 0;
  for (const s of asRows(data.sales)) zeroSaleItemCosts(s);
  for (const r of asRows(data.saleReturns)) {
    for (const i of asRows(r.items)) i.costAmount = 0;
  }
  for (const r of asRows(data.restocks)) r.buy = 0;
  for (const o of asRows(data.purchaseOrders)) {
    o.buyingPrice = 0;
    // Non-empty: the client snapshot validator rejects blank suppliers.
    o.supplier = "Not available";
  }
  // Expense rows are dropped, not zeroed: the client validator rejects
  // non-positive amounts, and attendants have no use for the rows.
  data.expenses = [];
  for (const c of asRows(data.closings)) {
    c.expectedCash = 0;
    c.expectedMpesa = 0;
    c.actualCash = 0;
    c.actualMpesa = 0;
  }
  return data;
}

function redactEventPayloadForAttendant(type: string, original: unknown): unknown {
  if (typeof original !== "object" || original === null) return original;
  const payload = JSON.parse(JSON.stringify(original)) as RowMap;
  switch (type) {
    case "saleCreated":
    case "saleVoided":
      zeroSaleItemCosts(payload);
      break;
    case "saleReturned":
      for (const i of asRows(payload.items)) i.costAmount = 0;
      break;
    case "productUpserted":
    case "restockCreated":
      payload.buy = 0;
      break;
    case "purchaseOrderCreated":
    case "purchaseOrderReceived":
    case "purchaseOrderCancelled":
      payload.buyingPrice = 0;
      payload.supplier = "Not available";
      break;
    case "expenseCreated":
    case "expenseVoided":
      // 1 KSh keeps the row valid for the client's snapshot validator
      // (amounts must be positive); the attendant UI never displays
      // expenses, and snapshot pushes restore canonical rows.
      payload.amount = 1;
      payload.category = "";
      payload.description = "";
      break;
    case "closingRecorded":
      payload.expectedCash = 0;
      payload.expectedMpesa = 0;
      payload.actualCash = 0;
      payload.actualMpesa = 0;
      break;
    default:
      // stockAdjusted / countRecorded carry quantities only.
      break;
  }
  return payload;
}

function productBuyMap(snapshotData: unknown): Map<string, number> {
  const map = new Map<string, number>();
  const rows = asRows((snapshotData as RowMap | null)?.products);
  for (const p of rows) {
    if (typeof p.id === "string" && typeof p.buy === "number") {
      map.set(p.id, p.buy);
    }
  }
  return map;
}

/** Overwrites every cost field in an attendant-pushed snapshot with the
 * canonical stored value (matched by entity id), stamps new attendant
 * sales/restock-requests from canonical product costs, and restores the
 * collections attendants cannot write. Returns the mutated copy. */
function canonicalizeAttendantSnapshot(
  data: RowMap,
  canonical: unknown,
): RowMap {
  const canon = (canonical ?? {}) as RowMap;
  const byId = (rows: RowMap[]) =>
    new Map(rows.map((r) => [String(r.id), r]));
  const canonProducts = byId(asRows(canon.products));
  const canonSales = byId(asRows(canon.sales));
  const canonRestocks = byId(asRows(canon.restocks));
  const canonOrders = byId(asRows(canon.purchaseOrders));
  const canonReturns = byId(asRows(canon.saleReturns));

  for (const p of asRows(data.products)) {
    const c = canonProducts.get(String(p.id));
    if (c && typeof c.buy === "number") p.buy = c.buy;
  }
  for (const s of asRows(data.sales)) {
    const canonSale = canonSales.get(String(s.id));
    const canonItems = new Map(
      asRows(canonSale?.items).map((i) => [String(i.productId), i]),
    );
    for (const item of asRows(s.items)) {
      const ci = canonItems.get(String(item.productId));
      if (ci && typeof ci.buy === "number") {
        item.buy = ci.buy;
        continue;
      }
      const cp = canonProducts.get(String(item.productId));
      if (cp && typeof cp.buy === "number") item.buy = cp.buy;
    }
  }
  for (const r of asRows(data.saleReturns)) {
    const canonReturn = canonReturns.get(String(r.id));
    const canonItems = new Map(
      asRows(canonReturn?.items).map((i) => [String(i.productId), i]),
    );
    const canonSale = canonSales.get(String(r.saleId));
    const saleItems = new Map(
      asRows(canonSale?.items).map((i) => [String(i.productId), i]),
    );
    for (const item of asRows(r.items)) {
      const ci = canonItems.get(String(item.productId));
      if (ci && typeof ci.costAmount === "number") {
        item.costAmount = ci.costAmount;
        continue;
      }
      const si = saleItems.get(String(item.productId));
      const cp = canonProducts.get(String(item.productId));
      const buy = (si?.buy as number) ?? (cp?.buy as number);
      if (typeof buy === "number" && typeof item.quantity === "number") {
        item.costAmount = buy * item.quantity;
      }
    }
  }
  for (const r of asRows(data.restocks)) {
    const c = canonRestocks.get(String(r.id));
    if (c && typeof c.buy === "number") {
      r.buy = c.buy;
      continue;
    }
    const cp = canonProducts.get(String(r.productId));
    if (cp && typeof cp.buy === "number") r.buy = cp.buy;
  }
  for (const o of asRows(data.purchaseOrders)) {
    const c = canonOrders.get(String(o.id));
    if (c) {
      if (typeof c.buyingPrice === "number") o.buyingPrice = c.buyingPrice;
      if (typeof c.supplier === "string") o.supplier = c.supplier;
    } else {
      // A new order from an attendant device is a restock request:
      // the owner sets supplier/cost when fulfilling it.
      o.buyingPrice = 0;
      o.actorRole = "attendant";
    }
  }
  for (const key of ["expenses", "closings", "counts", "adjustments"]) {
    if (canon[key] !== undefined) {
      data[key] = JSON.parse(JSON.stringify(canon[key]));
    }
  }
  // Team records are created on both device tiers (attendant
  // handovers/return requests, owner messages/decisions): merge by
  // id, preferring the canonical copy, so neither side's records are
  // lost when an attendant snapshot is stamped against the canon.
  for (const key of ["handovers", "returnRequests", "messages"]) {
    const localRows = asRows(data[key]);
    const canonRows = asRows(canon[key]);
    if (localRows.length === 0 && canonRows.length === 0) continue;
    const byId = new Map<string, RowMap>();
    for (const row of localRows) byId.set(String(row.id), row);
    for (const row of canonRows) byId.set(String(row.id), row);
    data[key] = [...byId.values()];
  }
  if (canon.deletedProductIds !== undefined) {
    data.deletedProductIds = JSON.parse(
      JSON.stringify(canon.deletedProductIds),
    );
  }
  return data;
}

async function pruneSnapshotVersions(shopId: string): Promise<void> {
  // Events already rolled into the latest snapshot (seq <= event_seq)
  // are redundant for new devices, which baseline from the snapshot.
  // Keep a 90-day grace window for long-offline devices; anything older
  // is dropped, and those devices detect the sequence gap on pull and
  // re-bootstrap from the snapshot instead.
  await pool.query(
    `delete from public.shop_events e
     where e.shop_id = $1
       and e.created_at < now() - interval '90 days'
       and e.seq <= coalesce(
             (select event_seq from public.shop_snapshots where shop_id = $1), 0)`,
    [shopId],
  );
  await pool.query(
    `delete from public.shop_snapshot_versions v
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
       )`,
    [shopId],
  );
}

function validateCredentials(body: Record<string, unknown>): {
  name: string;
  email: string;
  password: string;
} {
  const name = typeof body.name === "string" ? body.name.trim() : "";
  const email =
    typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  const password = typeof body.password === "string" ? body.password : "";
  if (!name || !email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new HttpError(400, "invalid_body");
  }
  if (password.length < 8) throw new HttpError(400, "weak_password");
  return { name, email, password };
}

// Creates a Neon Auth user server-side. Password is forwarded to Neon Auth
// over TLS and never stored here.
async function authSignUp(
  name: string,
  email: string,
  password: string,
): Promise<{ id: string; email: string }> {
  const base = process.env.NEON_AUTH_BASE_URL;
  if (!base) throw new HttpError(500, "auth_not_configured");
  const origin = process.env.APP_ORIGIN ?? "http://127.0.0.1:8080";
  const response = await fetch(`${base}/sign-up/email`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Origin: origin },
    body: JSON.stringify({ name, email, password }),
  });
  const body = (await response.json().catch(() => null)) as {
    user?: { id?: unknown; email?: unknown };
  } | null;
  const user = body?.user;
  if (!response.ok || typeof user?.id !== "string") {
    console.error("auth sign-up failed with status", response.status);
    throw new HttpError(400, "could_not_create_account");
  }
  return { id: user.id, email: String(user.email ?? email) };
}

// --- Neon Auth admin operations (email / password changes) ---
// Better Auth's admin endpoints (/admin/update-user,
// /admin/set-user-password) only accept a session whose Neon Auth role
// is `admin`; there is no server key. The Function therefore signs in
// as a dedicated service account (AUTH_SERVICE_EMAIL /
// AUTH_SERVICE_PASSWORD Function env, granted the Neon `admin` role
// once in the Neon Console) and caches its session cookie in memory.
// The password is forwarded to Neon Auth over TLS -- hashing happens
// there, and the plaintext is never stored by this Function. When the
// service account is not configured, email/password changes are
// refused (503) rather than half-applied to app_users alone, which
// would desync the login identifier from the profile row.
let authServiceCookie: string | null = null;
let authServiceCookieAt = 0;

function authServiceConfigured(): boolean {
  return Boolean(
    process.env.AUTH_SERVICE_EMAIL && process.env.AUTH_SERVICE_PASSWORD,
  );
}

function sessionCookiePair(setCookie: string | null): string | null {
  if (!setCookie) return null;
  const pairs = setCookie.matchAll(/([^=;,]+)=([^;,]*)/g);
  for (const match of pairs) {
    const name = match[1].trim();
    const value = match[2];
    if (name.includes("session_token") && value) {
      return `${name}=${value}`;
    }
  }
  return null;
}

async function getAuthServiceCookie(force = false): Promise<string> {
  if (!authServiceConfigured()) {
    throw new HttpError(503, "auth_admin_not_configured");
  }
  if (
    !force &&
    authServiceCookie &&
    Date.now() - authServiceCookieAt < 45 * 60 * 1000
  ) {
    return authServiceCookie;
  }
  const base = process.env.NEON_AUTH_BASE_URL;
  if (!base) throw new HttpError(500, "auth_not_configured");
  const origin = process.env.APP_ORIGIN ?? "http://127.0.0.1:8080";
  const response = await fetch(`${base}/sign-in/email`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Origin: origin },
    body: JSON.stringify({
      email: (process.env.AUTH_SERVICE_EMAIL ?? "").trim().toLowerCase(),
      password: process.env.AUTH_SERVICE_PASSWORD ?? "",
    }),
  });
  const getSetCookie = (
    response.headers as unknown as { getSetCookie?: () => string[] }
  ).getSetCookie?.bind(response.headers);
  const pair = sessionCookiePair(
    getSetCookie
      ? getSetCookie().join(", ")
      : response.headers.get("set-cookie"),
  );
  if (!response.ok || !pair) {
    console.error("auth service sign-in failed with status", response.status);
    throw new HttpError(502, "auth_update_failed");
  }
  authServiceCookie = pair;
  authServiceCookieAt = Date.now();
  return pair;
}

async function authAdminPost(path: string, body: Record<string, unknown>): Promise<void> {
  const base = process.env.NEON_AUTH_BASE_URL;
  if (!base) throw new HttpError(500, "auth_not_configured");
  const origin = process.env.APP_ORIGIN ?? "http://127.0.0.1:8080";
  for (let attempt = 0; attempt < 2; attempt++) {
    const cookie = await getAuthServiceCookie(attempt > 0);
    const response = await fetch(`${base}${path}`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Origin: origin,
        Cookie: cookie,
      },
      body: JSON.stringify(body),
    });
    if (response.ok) return;
    if (response.status === 401 && attempt === 0) continue;
    console.error("auth admin call failed", path, "status", response.status);
    throw new HttpError(502, "auth_update_failed");
  }
}

async function authUpdateUser(
  userId: string,
  data: { name?: string; email?: string },
): Promise<void> {
  await authAdminPost("/admin/update-user", { userId, data });
}

async function authSetUserPassword(
  userId: string,
  newPassword: string,
): Promise<void> {
  await authAdminPost("/admin/set-user-password", { userId, newPassword });
}

// Removes the Neon Auth login itself (not just the app profile) so a
// deleted user keeps no orphaned credential able to mint tokens.
async function authRemoveUser(userId: string): Promise<void> {
  await authAdminPost("/admin/remove-user", { userId });
}

export default async function handler(request: Request): Promise<Response> {
  const url = new URL(request.url);
  try {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders(request) });
    }

    if (url.pathname === "/" && request.method === "GET") {
      return jsonResponse(request, {
        service: "dukenyi-api",
        routes: [
          "GET /health",
          "POST /auth/register-owner",
          "POST /auth/register-admin",
          "GET /profile",
          "POST /profile/change-password",
          "POST /attendants",
          "GET /attendants",
          "PATCH /attendants/:id",
          "GET /admin/overview",
          "GET /admin/audit-log",
          "GET /admin/sync-health",
          "GET /admin/users",
          "POST /admin/users",
          "PATCH /admin/users/:id",
          "DELETE /admin/users/:id",
          "POST /snapshot",
          "GET /snapshot",
          "GET /snapshot/versions",
          "POST /events",
          "GET /events",
        ],
      });
    }

    if (url.pathname === "/health" && request.method === "GET") {
      // A cold compute can fail its first connection; one short retry
      // keeps a waking database from reporting as down.
      try {
        await pool.query("select 1");
      } catch {
        await new Promise((resolve) => setTimeout(resolve, 500));
        await pool.query("select 1");
      }
      return jsonResponse(request, {
        ok: true,
        database: true,
        branch: process.env.NEON_BRANCH ?? null,
      });
    }

    if (url.pathname === "/auth/register-owner" && request.method === "POST") {
      // Owner accounts are created by the platform admin only (the admin
      // dashboard's POST /admin/users is the primary path; this alias
      // enforces the same rule). Unauthenticated callers get 401 and
      // non-admin callers 403 -- there is no owner self sign-up, and the
      // app's sign-in screen offers no create-account path at all.
      // Attendants likewise never self-register: owners create them via
      // POST /attendants.
      const { userId: adminId } = await requireAdmin(request);
      const { name, email, password } = validateCredentials(await parseJson(request));
      const user = await authSignUp(name, email, password);
      const shopId = `shop-${user.id}`;
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, must_change_password, created_by) " +
          "values ($1, $2, $3, 'owner', $4, true, $5)",
        [user.id, email, name, shopId, adminId],
      );
      await audit("user_created", adminId, user.id, { role: "owner" });
      return jsonResponse(
        request,
        { userId: user.id, email, role: "owner", shopId },
        201,
      );
    }

    if (url.pathname === "/profile" && request.method === "GET") {
      const { profile } = await requireProfile(request);
      return jsonResponse(request, profile);
    }

    if (
      url.pathname === "/profile/change-password" &&
      request.method === "POST"
    ) {
      // Self-service password change (also the forced first sign-in
      // rotation for temporary passwords). The caller is proven by JWT;
      // the *current* password is then verified against Neon Auth using
      // the profile email (never a client-supplied address) so the
      // flag cannot be cleared without knowing the old password. The
      // new password is applied by the service account and never
      // stored here. Rate-limited because verification is an oracle.
      const { userId, profile } = await requireProfile(request);
      await enforceRateLimit(`pwchange:${userId}`, 5, 15 * 60 * 1000);
      const body = await parseJson(request);
      const currentPassword =
        typeof body.currentPassword === "string" ? body.currentPassword : "";
      const newPassword =
        typeof body.newPassword === "string" ? body.newPassword : "";
      if (!currentPassword) throw new HttpError(400, "invalid_body");
      if (newPassword.length < 8) throw new HttpError(400, "weak_password");
      if (!authServiceConfigured()) {
        throw new HttpError(503, "password_change_unavailable");
      }
      const base = process.env.NEON_AUTH_BASE_URL;
      if (!base) throw new HttpError(500, "auth_not_configured");
      const origin = process.env.APP_ORIGIN ?? "http://127.0.0.1:8080";
      const verify = await fetch(`${base}/sign-in/email`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Origin: origin },
        body: JSON.stringify({
          email: profile.email,
          password: currentPassword,
        }),
      });
      if (!verify.ok) {
        throw new HttpError(401, "invalid_current_password");
      }
      await authSetUserPassword(userId, newPassword);
      await pool.query(
        "update public.app_users set must_change_password = false where user_id = $1",
        [userId],
      );
      await audit("password_changed", userId, userId, {
        forced: profile.mustChangePassword,
      });
      return jsonResponse(request, { ok: true });
    }

    if (url.pathname === "/auth/register-admin" && request.method === "POST") {
      // Single platform admin, locked to the ADMIN_EMAIL env value.
      // Bootstrap is first-use only: once an admin profile exists the
      // endpoint is closed for good (403), and attempts are rate-
      // limited by IP -- knowing ADMIN_EMAIL after setup grants nothing.
      const { name, email, password } = validateCredentials(await parseJson(request));
      const adminEmail = (process.env.ADMIN_EMAIL ?? "").trim().toLowerCase();
      if (!adminEmail || email !== adminEmail) {
        throw new HttpError(403, "admin_not_permitted");
      }
      const existingAdmin = await pool.query(
        "select user_id from public.app_users where role = 'admin' limit 1",
      );
      if (existingAdmin.rows.length > 0) {
        throw new HttpError(403, "admin_exists");
      }
      await enforceRateLimit(
        `register-admin:${clientIp(request)}`,
        5,
        60 * 60 * 1000,
      );
      const user = await authSignUp(name, email, password);
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, created_by) " +
          "values ($1, $2, $3, 'admin', 'platform-admin', null)",
        [user.id, email, name],
      );
      await audit("admin_created", user.id, user.id, { role: "admin" });
      return jsonResponse(
        request,
        { userId: user.id, email, role: "admin", shopId: "platform-admin" },
        201,
      );
    }

    if (url.pathname === "/admin/audit-log" && request.method === "GET") {
      await requireAdmin(request);
      const limitParam = Number(url.searchParams.get("limit") ?? "100");
      const limit = Number.isFinite(limitParam)
        ? Math.min(500, Math.max(1, Math.floor(limitParam)))
        : 100;
      const { rows } = await pool.query(
        "select id, actor_id, target_id, action, metadata, created_at " +
          "from public.auth_audit_log order by created_at desc, id desc limit $1",
        [limit],
      );
      return jsonResponse(request, {
        entries: (rows as Record<string, unknown>[]).map((r) => ({
          id: r.id,
          actorId: r.actor_id,
          targetId: r.target_id,
          action: r.action,
          metadata: r.metadata,
          createdAt:
            r.created_at instanceof Date
              ? r.created_at.toISOString()
              : r.created_at,
        })),
      });
    }

    if (url.pathname === "/admin/overview" && request.method === "GET") {
      await requireAdmin(request);
      const countsRes = await pool.query(
        "select role, count(*)::int as n from public.app_users group by role");
      const roleCounts: Record<string, number> = { owner: 0, attendant: 0, admin: 0 };
      for (const row of countsRes.rows as { role: string; n: number }[]) {
        roleCounts[row.role] = row.n;
      }
      const shopsRes = await pool.query(
        "select count(distinct shop_id)::int as n from public.app_users where role = 'owner'");
      const recentUsersRes = await pool.query(
        "select user_id, email, display_name, role, shop_id, status, must_change_password, created_by, created_at " +
        "from public.app_users order by created_at desc limit 10");
      // Privacy: admins see platform/user counts only -- never shop
      // sales, revenue, or any recorded shop data. There is no admin
      // endpoint that returns shop snapshot contents.
      return jsonResponse(request, {
        users: {
          total: roleCounts.owner + roleCounts.attendant + roleCounts.admin,
          ...roleCounts,
        },
        shops: (shopsRes.rows[0] as { n: number }).n,
        recentUsers: (recentUsersRes.rows as Record<string, unknown>[]).map(profileRow),
      });
    }

    if (url.pathname === "/admin/sync-health" && request.method === "GET") {
      await requireAdmin(request);
      // Backup *metadata* only (when a shop last backed up, how many
      // versions/events exist) so stale shops can be spotted and helped.
      // Never returns snapshot or event contents.
      const { rows } = await pool.query(
        "select o.shop_id, o.email as owner_email, " +
          "(select count(*)::int from public.app_users u where u.shop_id = o.shop_id) as users, " +
          "s.updated_at as snapshot_updated_at, s.generation, " +
          "(select count(*)::int from public.shop_snapshot_versions v where v.shop_id = o.shop_id) as versions, " +
          "(select max(v.created_at) from public.shop_snapshot_versions v where v.shop_id = o.shop_id) as latest_version_at, " +
          "(select count(*)::int from public.shop_events e where e.shop_id = o.shop_id and e.generation = coalesce(s.generation, 1)) as events_current_generation, " +
          "(select max(e.created_at) from public.shop_events e where e.shop_id = o.shop_id) as latest_event_at " +
          "from public.app_users o " +
          "left join public.shop_snapshots s on s.shop_id = o.shop_id " +
          "where o.role = 'owner' " +
          "order by coalesce(s.updated_at, o.created_at) asc nulls first",
      );
      const shops = (rows as Record<string, unknown>[]).map((r) => ({
        shopId: r.shop_id,
        ownerEmail: r.owner_email,
        users: r.users,
        snapshotUpdatedAt: r.snapshot_updated_at,
        generation: r.generation,
        versions: r.versions,
        latestVersionAt: r.latest_version_at,
        eventsCurrentGeneration: r.events_current_generation,
        latestEventAt: r.latest_event_at,
      }));
      return jsonResponse(request, { shops });
    }

    if (url.pathname === "/admin/users" && request.method === "GET") {
      await requireAdmin(request);
      const roleFilter = url.searchParams.get("role");
      if (roleFilter && !["owner", "attendant", "admin"].includes(roleFilter)) {
        throw new HttpError(400, "invalid_role");
      }
      const { rows } = roleFilter
        ? await pool.query(
            "select user_id, email, display_name, role, shop_id, status, must_change_password, created_by, created_at " +
            "from public.app_users where role = $1 order by created_at desc limit 500",
            [roleFilter])
        : await pool.query(
            "select user_id, email, display_name, role, shop_id, status, must_change_password, created_by, created_at " +
            "from public.app_users order by created_at desc limit 500");
      return jsonResponse(request, {
        users: (rows as Record<string, unknown>[]).map(profileRow),
      });
    }

    if (url.pathname === "/admin/users" && request.method === "POST") {
      const { userId: adminId } = await requireAdmin(request);
      const body = await parseJson(request);
      const role = body.role;
      if (role !== "owner" && role !== "attendant") {
        throw new HttpError(400, "invalid_role");
      }
      const { name, email, password } = validateCredentials(body);
      let shopId: string;
      if (role === "attendant") {
        const targetShop = typeof body.shopId === "string" ? body.shopId : "";
        if (!targetShop) throw new HttpError(400, "shop_required");
        const ownerCheck = await pool.query(
          "select user_id from public.app_users where shop_id = $1 and role = 'owner' limit 1",
          [targetShop]);
        if (ownerCheck.rows.length === 0) {
          throw new HttpError(400, "shop_not_found");
        }
        shopId = targetShop;
      } else {
        shopId = "";
      }
      const user = await authSignUp(name, email, password);
      if (role === "owner") shopId = `shop-${user.id}`;
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, must_change_password, created_by) " +
          "values ($1, $2, $3, $4, $5, true, $6)",
        [user.id, email, name, role, shopId, adminId],
      );
      await audit("user_created", adminId, user.id, { role });
      return jsonResponse(
        request,
        { userId: user.id, email, role, shopId },
        201,
      );
    }

    if (url.pathname.startsWith("/admin/users/") && request.method === "PATCH") {
      const { userId: callerId } = await requireAdmin(request);
      const targetId = decodeURIComponent(url.pathname.slice("/admin/users/".length));
      if (!targetId) throw new HttpError(400, "invalid_body");
      if (targetId === callerId) throw new HttpError(400, "cannot_modify_self");
      const target = await getProfile(targetId);
      if (!target) throw new HttpError(404, "user_not_found");
      if (target.role === "admin") throw new HttpError(403, "cannot_modify_admin");
      const body = await parseJson(request);
      const sets: string[] = [];
      const params: unknown[] = [];
      const changedFields: string[] = [];
      if (body.displayName !== undefined) {
        if (typeof body.displayName !== "string" || !body.displayName.trim() || body.displayName.length > 100) {
          throw new HttpError(400, "invalid_body");
        }
        params.push(body.displayName.trim());
        sets.push(`display_name = $${params.length}`);
        changedFields.push("displayName");
      }
      if (body.role !== undefined) {
        if (body.role !== "owner" && body.role !== "attendant") {
          throw new HttpError(400, "invalid_role");
        }
        params.push(body.role);
        sets.push(`role = $${params.length}`);
        changedFields.push("role");
      }
      if (body.status !== undefined) {
        if (body.status !== "active" && body.status !== "suspended") {
          throw new HttpError(400, "invalid_status");
        }
        params.push(body.status);
        sets.push(`status = $${params.length}`);
        changedFields.push("status");
      }
      if (sets.length === 0) throw new HttpError(400, "invalid_body");
      params.push(targetId);
      await pool.query(
        `update public.app_users set ${sets.join(", ")} where user_id = $${params.length}`,
        params);
      await audit("user_updated", callerId, targetId, { fields: changedFields });
      return jsonResponse(request, await getProfile(targetId));
    }

    if (url.pathname.startsWith("/admin/users/") && request.method === "DELETE") {
      const { userId: callerId } = await requireAdmin(request);
      const targetId = decodeURIComponent(url.pathname.slice("/admin/users/".length));
      if (!targetId) throw new HttpError(400, "invalid_body");
      if (targetId === callerId) throw new HttpError(400, "cannot_delete_self");
      const target = await getProfile(targetId);
      if (!target) throw new HttpError(404, "user_not_found");
      if (target.role === "admin") throw new HttpError(403, "cannot_modify_admin");
      // Best effort: also remove the Neon Auth login so no orphaned
      // credential remains able to mint tokens. The profile deletion
      // below revokes app access regardless of the Auth outcome.
      let authRemoved = false;
      if (authServiceConfigured()) {
        try {
          await authRemoveUser(targetId);
          authRemoved = true;
        } catch (error) {
          console.error("auth user removal failed", targetId, error);
        }
      }
      await pool.query("delete from public.app_users where user_id = $1", [targetId]);
      await audit("user_deleted", callerId, targetId, {
        role: target.role,
        authRemoved,
      });
      return jsonResponse(request, { ok: true, deletedUserId: targetId });
    }

    if (url.pathname === "/attendants" && request.method === "POST") {
      const { profile } = await requireProfile(request);
      if (profile.role !== "owner") throw new HttpError(403, "owner_only");
      const { name, email, password } = validateCredentials(await parseJson(request));
      const user = await authSignUp(name, email, password);
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, must_change_password, created_by) " +
          "values ($1, $2, $3, 'attendant', $4, true, $5)",
        [user.id, email, name, profile.shopId, profile.userId],
      );
      await audit("attendant_created", profile.userId, user.id, {
        role: "attendant",
      });
      return jsonResponse(
        request,
        {
          userId: user.id,
          email,
          role: "attendant",
          shopId: profile.shopId,
        },
        201,
      );
    }

    if (url.pathname === "/attendants" && request.method === "GET") {
      const { profile } = await requireProfile(request);
      if (profile.role !== "owner") throw new HttpError(403, "owner_only");
      const { rows } = await pool.query(
        "select user_id, email, display_name, role, shop_id, status, must_change_password, created_by, created_at " +
          "from public.app_users where shop_id = $1 and role = 'attendant' order by created_at",
        [profile.shopId],
      );
      const attendants = (rows as Record<string, unknown>[]).map((r) => ({
        userId: r.user_id,
        email: r.email,
        displayName: r.display_name,
        status: r.status,
        mustChangePassword: r.must_change_password === true,
        createdAt: r.created_at,
      }));
      return jsonResponse(request, { attendants });
    }

    if (url.pathname.startsWith("/attendants/") && request.method === "PATCH") {
      // Owner updates one of their own shop's attendants: display name,
      // login email, password and status. Email/password changes go to
      // Neon Auth first (via the service account above); app_users is
      // updated only after Neon Auth accepts, so the profile row can
      // never point at an identifier the attendant cannot sign in with.
      // Name-only and status-only edits need no Neon Auth call.
      const { profile } = await requireProfile(request);
      if (profile.role !== "owner") throw new HttpError(403, "owner_only");
      const targetId = decodeURIComponent(url.pathname.slice("/attendants/".length));
      if (!targetId || targetId.includes("/")) {
        throw new HttpError(400, "invalid_body");
      }
      const target = await getProfile(targetId);
      if (!target || target.role !== "attendant" || target.shopId !== profile.shopId) {
        throw new HttpError(404, "attendant_not_found");
      }
      const body = await parseJson(request);
      let displayName: string | undefined;
      let email: string | undefined;
      let password: string | undefined;
      let status: string | undefined;
      if (body.displayName !== undefined) {
        if (
          typeof body.displayName !== "string" ||
          !body.displayName.trim() ||
          body.displayName.trim().length > 100
        ) {
          throw new HttpError(400, "invalid_body");
        }
        displayName = body.displayName.trim();
      }
      if (body.email !== undefined) {
        const clean = typeof body.email === "string"
          ? body.email.trim().toLowerCase()
          : "";
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(clean)) {
          throw new HttpError(400, "invalid_body");
        }
        email = clean;
      }
      if (body.password !== undefined && body.password !== "") {
        if (typeof body.password !== "string" || body.password.length < 8) {
          throw new HttpError(400, "weak_password");
        }
        password = body.password;
      }
      if (body.status !== undefined) {
        if (body.status !== "active" && body.status !== "suspended") {
          throw new HttpError(400, "invalid_status");
        }
        status = body.status;
      }
      if (
        displayName === undefined &&
        email === undefined &&
        password === undefined &&
        status === undefined
      ) {
        throw new HttpError(400, "invalid_body");
      }
      if (email !== undefined && email !== target.email) {
        const clash = await pool.query(
          "select user_id from public.app_users where lower(email) = $1 and user_id <> $2 limit 1",
          [email, targetId],
        );
        if (clash.rows.length > 0) throw new HttpError(409, "email_taken");
      }
      const emailChanged = email !== undefined && email !== target.email;
      const nameChanged =
        displayName !== undefined && displayName !== target.displayName;
      if ((emailChanged || password !== undefined) && !authServiceConfigured()) {
        throw new HttpError(503, "auth_admin_not_configured");
      }
      if (emailChanged || nameChanged) {
        await authUpdateUser(targetId, {
          ...(emailChanged ? { email } : {}),
          ...(nameChanged ? { name: displayName } : {}),
        });
      }
      if (password !== undefined) {
        try {
          await authSetUserPassword(targetId, password);
        } catch (error) {
          // Best-effort revert of the Auth-side rename/re-email above so
          // a failed password change leaves no half-applied update.
          if (emailChanged || nameChanged) {
            try {
              await authUpdateUser(targetId, {
                ...(emailChanged ? { email: target.email } : {}),
                ...(nameChanged && target.displayName
                  ? { name: target.displayName }
                  : {}),
              });
            } catch {
              // Surfaced to the caller as the original failure.
            }
          }
          throw error;
        }
      }
      const sets: string[] = [];
      const params: unknown[] = [];
      const changedFields: string[] = [];
      if (displayName !== undefined) {
        params.push(displayName);
        sets.push(`display_name = $${params.length}`);
        changedFields.push("displayName");
      }
      if (email !== undefined) {
        params.push(email);
        sets.push(`email = $${params.length}`);
        changedFields.push("email");
      }
      if (status !== undefined) {
        params.push(status);
        sets.push(`status = $${params.length}`);
        changedFields.push("status");
      }
      if (password !== undefined) {
        // An owner-set password is a temporary credential the attendant
        // must rotate at next sign-in.
        params.push(true);
        sets.push(`must_change_password = $${params.length}`);
        changedFields.push("password");
      }
      if (sets.length > 0) {
        params.push(targetId);
        await pool.query(
          `update public.app_users set ${sets.join(", ")} where user_id = $${params.length}`,
          params,
        );
      }
      await audit("attendant_updated", profile.userId, targetId, {
        fields: changedFields,
      });
      return jsonResponse(request, await getProfile(targetId));
    }

    if (url.pathname === "/events" && request.method === "POST") {
      const { userId, profile } = await requireProfile(request);
      const body = (await parseJson(request)) as {
        shopId?: unknown;
        events?: unknown;
      };
      if (
        typeof body.shopId !== "string" ||
        body.shopId.length === 0 ||
        body.shopId.length > 100 ||
        !Array.isArray(body.events) ||
        body.events.length === 0 ||
        body.events.length > 500
      ) {
        throw new HttpError(400, "invalid_body");
      }
      if (body.shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      const eventTypes = new Set([
        "saleCreated",
        "saleVoided",
        "saleReturned",
        "restockCreated",
        "purchaseOrderCreated",
        "purchaseOrderReceived",
        "purchaseOrderCancelled",
        "expenseCreated",
        "expenseVoided",
        "productUpserted",
        "productDeleted",
        "stockAdjusted",
        "closingRecorded",
        "countRecorded",
        "handoverRecorded",
        "returnRequestCreated",
        "returnRequestDecided",
        "messageCreated",
      ]);
      type ValidEvent = {
        eventId: string;
        type: string;
        entityId: string;
        payload: Record<string, unknown>;
        deviceId: string | null;
        clientCreatedAt: string | null;
      };
      const seen = new Set<string>();
      const events: ValidEvent[] = [];
      for (const raw of body.events as Record<string, unknown>[]) {
        if (typeof raw !== "object" || raw === null) {
          throw new HttpError(400, "invalid_event");
        }
        const eventId = raw.eventId;
        const type = raw.type;
        const entityId = raw.entityId;
        const payload = raw.payload;
        if (
          typeof eventId !== "string" ||
          eventId.length === 0 ||
          eventId.length > 100 ||
          typeof type !== "string" ||
          !eventTypes.has(type) ||
          typeof entityId !== "string" ||
          entityId.length === 0 ||
          entityId.length > 100 ||
          typeof payload !== "object" ||
          payload === null ||
          Array.isArray(payload) ||
          new TextEncoder().encode(JSON.stringify(payload)).length > 65_536
        ) {
          throw new HttpError(400, "invalid_event");
        }
        if (seen.has(eventId)) continue;
        seen.add(eventId);
        let clientCreatedAt: string | null = null;
        if (typeof raw.createdAt === "string" && raw.createdAt.length > 0) {
          if (Number.isNaN(Date.parse(raw.createdAt))) {
            throw new HttpError(400, "invalid_event");
          }
          clientCreatedAt = raw.createdAt;
        }
        events.push({
          eventId,
          type,
          entityId,
          payload: payload as Record<string, unknown>,
          deviceId:
            typeof raw.deviceId === "string" && raw.deviceId.length <= 100
              ? raw.deviceId
              : null,
          clientCreatedAt,
        });
      }
      // Product catalog edits are owner-only, enforced here as well as in
      // the client, so a tampered client cannot rewrite another shop's
      // (or even its own attendant-tier) product definitions.
      if (
        profile.role !== "owner" &&
        events.some(
          (e) =>
            e.type === "productUpserted" ||
            e.type === "productDeleted" ||
            e.type === "messageCreated" ||
            e.type === "returnRequestDecided",
        )
      ) {
        throw new HttpError(403, "product_events_owner_only");
      }
      // Attendants may only push sales they ring up and restock
      // requests. Costs and operator identity are stamped here from
      // the stored snapshot/profile, never trusted from the client
      // (whose copy of the data is redacted — see above).
      if (profile.role === "attendant") {
        const allowed = new Set([
          "saleCreated",
          "purchaseOrderCreated",
          "handoverRecorded",
          "returnRequestCreated",
        ]);
        if (events.some((e) => !allowed.has(e.type))) {
          throw new HttpError(403, "attendant_event_not_allowed");
        }
        let canonicalProducts = new Map<string, number>();
        const canonRes = await pool.query<{ data: unknown }>(
          "select data from public.shop_snapshots where shop_id = $1",
          [body.shopId],
        );
        if (canonRes.rows.length > 0) {
          canonicalProducts = productBuyMap(canonRes.rows[0].data);
        }
        for (const e of events) {
          if (e.type === "saleCreated") {
            e.payload.role = "attendant";
            e.payload.operatorId = userId;
            e.payload.operatorName =
              profile.displayName ??
              e.payload.operatorName ??
              profile.email;
            for (const item of asRows(e.payload.items)) {
              const buy = canonicalProducts.get(String(item.productId));
              if (buy !== undefined) item.buy = buy;
            }
          } else if (e.type === "purchaseOrderCreated") {
            e.payload.buyingPrice = 0;
            e.payload.actorRole = "attendant";
          } else if (e.type === "handoverRecorded") {
            // Stamp identity from the profile, never the client copy.
            e.payload.operatorId = userId;
            e.payload.operatorName =
              profile.displayName ?? profile.email;
          } else if (e.type === "returnRequestCreated") {
            e.payload.requestedById = userId;
            e.payload.requestedByName =
              profile.displayName ?? profile.email;
          }
        }
      }

      const client = await pool.connect();
      let accepted = 0;
      let latestSeq = 0;
      let generation = 1;
      try {
        await client.query("begin");
        const genRes = await client.query<{ g: number }>(
          "select greatest(" +
            "coalesce((select generation from public.shop_snapshots where shop_id = $1), 1), " +
            "coalesce((select max(generation) from public.shop_snapshot_versions where shop_id = $1), 1)" +
            ")::int as g",
          [body.shopId],
        );
        generation = genRes.rows[0].g;
        for (const e of events) {
          const inserted = await client.query(
            `insert into public.shop_events
               (event_id, shop_id, generation, type, entity_id, payload,
                device_id, actor_id, client_created_at)
             values ($1, $2, $3, $4, $5, $6, $7, $8, $9)
             on conflict (event_id) do nothing returning seq`,
            [
              e.eventId,
              body.shopId,
              generation,
              e.type,
              e.entityId,
              JSON.stringify(e.payload),
              e.deviceId,
              userId,
              e.clientCreatedAt,
            ],
          );
          if (inserted.rows.length > 0) accepted++;
        }
        const seqRes = await client.query<{ max_seq: string | null }>(
          "select max(seq)::text as max_seq from public.shop_events " +
            "where shop_id = $1 and generation = $2",
          [body.shopId, generation],
        );
        latestSeq = Number(seqRes.rows[0].max_seq ?? 0);
        await client.query("commit");
      } catch (error) {
        try {
          await client.query("rollback");
        } catch {
          // Connection may already be broken; nothing to roll back.
        }
        throw error;
      } finally {
        client.release();
      }
      return jsonResponse(request, {
        ok: true,
        shopId: body.shopId,
        accepted,
        duplicates: events.length - accepted,
        latestSeq,
        generation,
      }, 201);
    }

    if (url.pathname === "/events" && request.method === "GET") {
      const { profile } = await requireProfile(request);
      const shopId = url.searchParams.get("shopId");
      if (!shopId) throw new HttpError(400, "shopId_required");
      if (shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      const afterSeq = Math.max(
        0,
        Math.floor(Number(url.searchParams.get("afterSeq") ?? "0") || 0),
      );
      const limitParam = Number(url.searchParams.get("limit") ?? "200");
      const limit = Number.isFinite(limitParam)
        ? Math.min(500, Math.max(1, Math.floor(limitParam)))
        : 200;
      const genRes = await pool.query<{ g: number }>(
        "select greatest(" +
          "coalesce((select generation from public.shop_snapshots where shop_id = $1), 1), " +
          "coalesce((select max(generation) from public.shop_snapshot_versions where shop_id = $1), 1)" +
          ")::int as g",
        [shopId],
      );
      const generation = genRes.rows[0].g;
      const { rows } = await pool.query(
        "select seq, event_id, type, entity_id, payload, device_id, actor_id, " +
          "client_created_at, created_at from public.shop_events " +
          "where shop_id = $1 and generation = $2 and seq > $3 " +
          "order by seq asc limit $4",
        [shopId, generation, afterSeq, limit],
      );
      const seqRes = await pool.query<{
        max_seq: string | null;
        min_seq: string | null;
      }>(
        "select max(seq)::text as max_seq, min(seq)::text as min_seq " +
          "from public.shop_events " +
          "where shop_id = $1 and generation = $2",
        [shopId, generation],
      );
      const latestSeq = Number(seqRes.rows[0].max_seq ?? 0);
      // Oldest sequence still available; when none remain it is reported
      // as latestSeq + 1 so lagging devices detect the gap and
      // re-bootstrap from the snapshot instead of silently skipping.
      const oldestSeq = seqRes.rows[0].min_seq
        ? Number(seqRes.rows[0].min_seq)
        : latestSeq + 1;
      const events = (rows as Record<string, unknown>[]).map((r) => ({
        seq: Number(r.seq),
        eventId: r.event_id,
        type: r.type,
        entityId: r.entity_id,
        payload:
          profile.role === "attendant"
            ? redactEventPayloadForAttendant(r.type as string, r.payload)
            : r.payload,
        deviceId: r.device_id,
        actorId: r.actor_id,
        createdAt:
          r.client_created_at ??
          (r.created_at instanceof Date
            ? r.created_at.toISOString()
            : r.created_at),
        serverCreatedAt:
          r.created_at instanceof Date
            ? r.created_at.toISOString()
            : r.created_at,
      }));
      return jsonResponse(request, {
        shopId,
        generation,
        latestSeq,
        oldestSeq,
        events,
      });
    }

    if (url.pathname === "/snapshot" && request.method === "POST") {
      const { userId, profile } = await requireProfile(request);
      const body = (await parseJson(request)) as {
        shopId?: unknown;
        data?: unknown;
        dataGzip?: unknown;
        versionId?: unknown;
        dataHash?: unknown;
        deviceId?: unknown;
        generation?: unknown;
        replace?: unknown;
      };
      if (
        typeof body.shopId !== "string" ||
        body.shopId.length === 0 ||
        body.shopId.length > 100
      ) {
        throw new HttpError(400, "invalid_body");
      }
      if (body.shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      let rawData: unknown = body.data;
      if (typeof body.dataGzip === "string") {
        if (
          body.dataGzip.length === 0 ||
          body.dataGzip.length > MAX_GZIP_BASE64_CHARS
        ) {
          throw new HttpError(413, "snapshot_too_large");
        }
        try {
          const unzipped = gunzipSync(Buffer.from(body.dataGzip, "base64"), {
            maxOutputLength: MAX_SNAPSHOT_BYTES + 1024,
          });
          rawData = JSON.parse(unzipped.toString("utf8"));
        } catch (error) {
          const code = (error as { code?: string })?.code;
          if (code === "ERR_BUFFER_TOO_LARGE") {
            throw new HttpError(413, "snapshot_too_large");
          }
          throw new HttpError(400, "invalid_body");
        }
      }
      if (
        typeof rawData !== "object" ||
        rawData === null ||
        Array.isArray(rawData)
      ) {
        throw new HttpError(400, "invalid_body");
      }
      const data = rawData as Record<string, unknown>;
      const validatedInitial = validateSnapshotData(data);
      let schemaVersion = validatedInitial.version;
      let counts = validatedInitial.counts;
      let computedHash = shopDataHash(data);
      let effectiveData: Record<string, unknown> = data;
      if (
        typeof body.dataHash === "string" &&
        body.dataHash.length > 0 &&
        body.dataHash !== computedHash
      ) {
        throw new HttpError(400, "hash_mismatch");
      }
      const replace = body.replace === true;
      if (replace && profile.role !== "owner") {
        throw new HttpError(403, "replace_owner_only");
      }
      // An attendant device holds redacted costs, so canonicalize its
      // snapshot against the stored copy before storing: the hash and
      // counts below describe what is actually saved.
      if (profile.role === "attendant") {
        const canonRes = await pool.query<{ data: unknown }>(
          "select data from public.shop_snapshots where shop_id = $1",
          [body.shopId],
        );
        if (canonRes.rows.length > 0) {
          effectiveData = canonicalizeAttendantSnapshot(
            JSON.parse(JSON.stringify(data)) as Record<string, unknown>,
            canonRes.rows[0].data,
          );
          const validated = validateSnapshotData(effectiveData);
          schemaVersion = validated.version;
          counts = validated.counts;
          computedHash = shopDataHash(effectiveData);
        }
      }
      const versionId =
        typeof body.versionId === "string" &&
        body.versionId.length > 0 &&
        body.versionId.length <= 100
          ? body.versionId
          : randomUUID();
      const deviceId =
        typeof body.deviceId === "string" && body.deviceId.length <= 100
          ? body.deviceId
          : null;
      const sizeBytes = new TextEncoder().encode(
        JSON.stringify(effectiveData),
      ).length;

      const client = await pool.connect();
      let result: Record<string, unknown>;
      try {
        await client.query("begin");
        const existing = await client.query<{
          id: string;
          data_hash: string;
          generation: number;
          created_at: Date;
        }>(
          "select id, data_hash, generation, created_at " +
            "from public.shop_snapshot_versions where id = $1",
          [versionId],
        );
        if (existing.rows.length > 0) {
          const row = existing.rows[0];
          if (row.data_hash !== computedHash) {
            throw new HttpError(409, "version_conflict");
          }
          // Idempotent retry of a push whose response was lost.
          await client.query("commit");
          return jsonResponse(request, {
            ok: true,
            shopId: body.shopId,
            versionId: row.id,
            dataHash: row.data_hash,
            generation: row.generation,
            updatedAt: row.created_at,
            deduplicated: true,
          }, 201);
        }

        const genRes = await client.query<{
          generation: number;
          version_count: number;
        }>(
          "select coalesce(max(generation), 1)::int as generation, " +
            "count(*)::int as version_count " +
            "from public.shop_snapshot_versions where shop_id = $1",
          [body.shopId],
        );
        const currentGeneration = genRes.rows[0].generation;
        const hasVersions = genRes.rows[0].version_count > 0;
        let newGeneration = currentGeneration;
        if (replace) {
          newGeneration = hasVersions ? currentGeneration + 1 : 1;
        } else if (
          typeof body.generation === "number" &&
          body.generation !== currentGeneration
        ) {
          throw new HttpError(409, "stale_generation");
        }

        if (!replace) {
          const latest = await client.query<{ data: Record<string, unknown> }>(
            "select data from public.shop_snapshots where shop_id = $1",
            [body.shopId],
          );
          if (latest.rows.length > 0) {
            const existingCounts = snapshotCounts(latest.rows[0].data);
            if (
              (existingCounts.products > 0 || existingCounts.sales > 0) &&
              counts.products === 0 &&
              counts.sales === 0
            ) {
              throw new HttpError(409, "empty_snapshot_rejected");
            }
          }
        }

        await client.query(
          `insert into public.shop_snapshot_versions
             (id, shop_id, data, data_hash, generation, schema_version,
              record_counts, size_bytes, created_by, device_id)
           values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
          [
            versionId,
            body.shopId,
            JSON.stringify(effectiveData),
            computedHash,
            newGeneration,
            schemaVersion,
            JSON.stringify(counts),
            sizeBytes,
            userId,
            deviceId,
          ],
        );
        const seqRes = await client.query<{ event_seq: string | number }>(
          "select coalesce(max(seq), 0)::text as event_seq " +
            "from public.shop_events where shop_id = $1 and generation = $2",
          [body.shopId, newGeneration],
        );
        const eventSeq = Number(seqRes.rows[0].event_seq);
        const pointer = await client.query<{ updated_at: Date }>(
          `insert into public.shop_snapshots
             (shop_id, data, updated_by, updated_at, generation, latest_version_id, event_seq, data_hash)
           values ($1, $2, $3, now(), $4, $5, $6, $7)
           on conflict (shop_id) do update
             set data = excluded.data, updated_by = excluded.updated_by,
                 updated_at = now(), generation = excluded.generation,
                 latest_version_id = excluded.latest_version_id,
                 event_seq = excluded.event_seq, data_hash = excluded.data_hash
           returning updated_at`,
          [
            body.shopId,
            JSON.stringify(effectiveData),
            userId,
            newGeneration,
            versionId,
            eventSeq,
            computedHash,
          ],
        );
        await client.query("commit");
        result = {
          ok: true,
          shopId: body.shopId,
          versionId,
          dataHash: computedHash,
          generation: newGeneration,
          updatedAt: pointer.rows[0].updated_at,
        };
      } catch (error) {
        try {
          await client.query("rollback");
        } catch {
          // Connection may already be broken; nothing to roll back.
        }
        throw error;
      } finally {
        client.release();
      }
      // Retention pruning is housekeeping: never fail a successful push.
      try {
        await pruneSnapshotVersions(body.shopId as string);
      } catch (error) {
        console.error("snapshot version pruning failed", error);
      }
      return jsonResponse(request, result!, 201);
    }

    if (url.pathname === "/snapshot/versions" && request.method === "GET") {
      const { profile } = await requireProfile(request);
      const shopId = url.searchParams.get("shopId");
      if (!shopId) throw new HttpError(400, "shopId_required");
      if (shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      const limitParam = Number(url.searchParams.get("limit") ?? "50");
      const limit = Number.isFinite(limitParam)
        ? Math.min(200, Math.max(1, Math.floor(limitParam)))
        : 50;
      const { rows } = await pool.query(
        "select id, data_hash, generation, schema_version, record_counts, " +
          "size_bytes, created_by, device_id, created_at " +
          "from public.shop_snapshot_versions where shop_id = $1 " +
          "order by created_at desc limit $2",
        [shopId, limit],
      );
      const versions = (rows as Record<string, unknown>[]).map((r) => ({
        id: r.id,
        dataHash: r.data_hash,
        generation: r.generation,
        schemaVersion: r.schema_version,
        recordCounts: r.record_counts,
        sizeBytes: r.size_bytes,
        createdBy: r.created_by,
        deviceId: r.device_id,
        createdAt: r.created_at,
      }));
      return jsonResponse(request, { shopId, versions });
    }

    if (url.pathname === "/snapshot" && request.method === "GET") {
      const { profile } = await requireProfile(request);
      const shopId = url.searchParams.get("shopId");
      if (!shopId) throw new HttpError(400, "shopId_required");
      if (shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      const versionId = url.searchParams.get("versionId");
      if (versionId) {
        const { rows } = await pool.query(
          "select id, data, data_hash, generation, created_at " +
            "from public.shop_snapshot_versions where id = $1 and shop_id = $2",
          [versionId, shopId],
        );
        if (rows.length === 0) {
          return jsonResponse(request, { error: "snapshot_not_found" }, 404);
        }
        const row = rows[0] as Record<string, unknown>;
        return jsonResponse(request, {
          shopId,
          versionId: row.id,
          data:
            profile.role === "attendant"
              ? redactSnapshotForAttendant(row.data)
              : row.data,
          dataHash: row.data_hash,
          generation: row.generation,
          updatedAt: row.created_at,
        });
      }
      const { rows } = await pool.query(
        "select data, updated_at, updated_by, latest_version_id, generation, event_seq, data_hash " +
          "from public.shop_snapshots where shop_id = $1",
        [shopId],
      );
      if (rows.length === 0) {
        return jsonResponse(request, { error: "snapshot_not_found" }, 404);
      }
      const row = rows[0] as Record<string, unknown>;
      const meta: Record<string, unknown> = {
        shopId,
        versionId: row.latest_version_id ?? null,
        dataHash: row.data_hash ?? shopDataHash(row.data),
        generation: row.generation ?? 1,
        eventSeq: Number(row.event_seq ?? 0),
        updatedAt: row.updated_at,
        updatedBy: row.updated_by,
      };
      if (url.searchParams.get("meta") === "1") {
        return jsonResponse(request, meta);
      }
      return jsonResponse(request, {
        ...meta,
        // dataHash stays the canonical stored hash; only the payload
        // handed to an attendant is redacted.
        data:
          profile.role === "attendant"
            ? redactSnapshotForAttendant(row.data)
            : row.data,
      });
    }

    return jsonResponse(request, { error: "not_found" }, 404);
  } catch (error) {
    if (error instanceof HttpError) {
      return jsonResponse(request, { error: error.message }, error.status);
    }
    console.error(error);
    return jsonResponse(request, { error: "internal_error" }, 500);
  }
}
