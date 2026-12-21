import { attachDatabasePool } from "@neon/functions";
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
  status: string;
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
    status: (r.status as string | null) ?? "active",
    createdBy: (r.created_by as string | null) ?? null,
    createdAt: r.created_at,
  };
}

async function getProfile(userId: string): Promise<Profile | null> {
  const { rows } = await pool.query(
    "select user_id, email, display_name, role, shop_id, status, created_by, created_at " +
      "from public.app_users where user_id = $1",
    [userId],
  );
  if (rows.length === 0) return null;
  return profileRow(rows[0] as Record<string, unknown>);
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

async function parseJson(request: Request): Promise<Record<string, unknown>> {
  try {
    return (await request.json()) as Record<string, unknown>;
  } catch {
    throw new HttpError(400, "invalid_json");
  }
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
          "POST /attendants",
          "GET /attendants",
          "GET /admin/overview",
          "GET /admin/users",
          "POST /admin/users",
          "PATCH /admin/users/:id",
          "DELETE /admin/users/:id",
          "POST /admin/shop-access",
          "POST /snapshot",
          "GET /snapshot",
        ],
      });
    }

    if (url.pathname === "/health" && request.method === "GET") {
      await pool.query("select 1");
      return jsonResponse(request, {
        ok: true,
        database: true,
        branch: process.env.NEON_BRANCH ?? null,
      });
    }

    if (url.pathname === "/auth/register-owner" && request.method === "POST") {
      // Owner self sign-up is restricted to the development allowlist
      // (OWNER_ALLOWLIST Function env). Attendants never self-register:
      // owners create them via POST /attendants.
      const { name, email, password } = validateCredentials(await parseJson(request));
      const allowlist = (process.env.OWNER_ALLOWLIST ?? "")
        .split(",")
        .map((entry) => entry.trim().toLowerCase())
        .filter(Boolean);
      if (!allowlist.includes(email)) {
        throw new HttpError(403, "owner_not_permitted");
      }
      const user = await authSignUp(name, email, password);
      const shopId = `shop-${user.id}`;
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, created_by) " +
          "values ($1, $2, $3, 'owner', $4, null)",
        [user.id, email, name, shopId],
      );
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

    if (url.pathname === "/auth/register-admin" && request.method === "POST") {
      // Single platform admin, locked to the ADMIN_EMAIL env value.
      const { name, email, password } = validateCredentials(await parseJson(request));
      const adminEmail = (process.env.ADMIN_EMAIL ?? "").trim().toLowerCase();
      if (!adminEmail || email !== adminEmail) {
        throw new HttpError(403, "admin_not_permitted");
      }
      const user = await authSignUp(name, email, password);
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, created_by) " +
          "values ($1, $2, $3, 'admin', 'platform-admin', null)",
        [user.id, email, name],
      );
      return jsonResponse(
        request,
        { userId: user.id, email, role: "admin", shopId: "platform-admin" },
        201,
      );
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
        "select user_id, email, display_name, role, shop_id, status, created_by, created_at " +
        "from public.app_users order by created_at desc limit 10");
      // Privacy: admins see platform/user counts and the access audit
      // log only -- never shop sales or revenue figures. Shop data is
      // available solely through the audited break-glass endpoint.
      const accessLogRes = await pool.query(
        "select admin_email, shop_id, reason, accessed_at " +
        "from public.admin_access_log order by accessed_at desc limit 10");
      return jsonResponse(request, {
        users: {
          total: roleCounts.owner + roleCounts.attendant + roleCounts.admin,
          ...roleCounts,
        },
        shops: (shopsRes.rows[0] as { n: number }).n,
        recentUsers: (recentUsersRes.rows as Record<string, unknown>[]).map(profileRow),
        accessLog: (accessLogRes.rows as Record<string, unknown>[]).map((r) => ({
          adminEmail: r.admin_email,
          shopId: r.shop_id,
          reason: r.reason,
          accessedAt: r.accessed_at,
        })),
      });
    }

    if (url.pathname === "/admin/users" && request.method === "GET") {
      await requireAdmin(request);
      const roleFilter = url.searchParams.get("role");
      if (roleFilter && !["owner", "attendant", "admin"].includes(roleFilter)) {
        throw new HttpError(400, "invalid_role");
      }
      const { rows } = roleFilter
        ? await pool.query(
            "select user_id, email, display_name, role, shop_id, status, created_by, created_at " +
            "from public.app_users where role = $1 order by created_at desc limit 500",
            [roleFilter])
        : await pool.query(
            "select user_id, email, display_name, role, shop_id, status, created_by, created_at " +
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
        "insert into public.app_users (user_id, email, display_name, role, shop_id, created_by) " +
          "values ($1, $2, $3, $4, $5, $6)",
        [user.id, email, name, role, shopId, adminId],
      );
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
      if (body.displayName !== undefined) {
        if (typeof body.displayName !== "string" || !body.displayName.trim() || body.displayName.length > 100) {
          throw new HttpError(400, "invalid_body");
        }
        params.push(body.displayName.trim());
        sets.push(`display_name = $${params.length}`);
      }
      if (body.role !== undefined) {
        if (body.role !== "owner" && body.role !== "attendant") {
          throw new HttpError(400, "invalid_role");
        }
        params.push(body.role);
        sets.push(`role = $${params.length}`);
      }
      if (body.status !== undefined) {
        if (body.status !== "active" && body.status !== "suspended") {
          throw new HttpError(400, "invalid_status");
        }
        params.push(body.status);
        sets.push(`status = $${params.length}`);
      }
      if (sets.length === 0) throw new HttpError(400, "invalid_body");
      params.push(targetId);
      await pool.query(
        `update public.app_users set ${sets.join(", ")} where user_id = $${params.length}`,
        params);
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
      await pool.query("delete from public.app_users where user_id = $1", [targetId]);
      return jsonResponse(request, { ok: true, deletedUserId: targetId });
    }

    if (url.pathname === "/admin/shop-access" && request.method === "POST") {
      // Break-glass: admins get shop snapshot data only through this
      // audited endpoint (reason required, logged before the fetch).
      const { userId: adminId, profile: admin } = await requireAdmin(request);
      const body = await parseJson(request);
      const shopId = typeof body.shopId === "string" ? body.shopId : "";
      const reason = typeof body.reason === "string" ? body.reason.trim() : "";
      if (!shopId) throw new HttpError(400, "shop_required");
      if (reason.length < 10) throw new HttpError(400, "reason_required");
      const ownerCheck = await pool.query(
        "select user_id from public.app_users where shop_id = $1 and role = 'owner' limit 1",
        [shopId]);
      if (ownerCheck.rows.length === 0) {
        throw new HttpError(400, "shop_not_found");
      }
      await pool.query(
        "insert into public.admin_access_log (admin_user_id, admin_email, shop_id, reason) " +
          "values ($1, $2, $3, $4)",
        [adminId, admin.email, shopId, reason]);
      const { rows } = await pool.query(
        "select data, updated_at, updated_by from public.shop_snapshots where shop_id = $1",
        [shopId]);
      if (rows.length === 0) {
        throw new HttpError(404, "snapshot_not_found");
      }
      const row = rows[0] as Record<string, unknown>;
      return jsonResponse(request, {
        shopId,
        updatedAt: row.updated_at,
        updatedBy: row.updated_by,
        data: row.data,
      });
    }

    if (url.pathname === "/attendants" && request.method === "POST") {
      const { profile } = await requireProfile(request);
      if (profile.role !== "owner") throw new HttpError(403, "owner_only");
      const { name, email, password } = validateCredentials(await parseJson(request));
      const user = await authSignUp(name, email, password);
      await pool.query(
        "insert into public.app_users (user_id, email, display_name, role, shop_id, created_by) " +
          "values ($1, $2, $3, 'attendant', $4, $5)",
        [user.id, email, name, profile.shopId, profile.userId],
      );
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
        "select user_id, email, display_name, role, shop_id, status, created_by, created_at " +
          "from public.app_users where shop_id = $1 and role = 'attendant' order by created_at",
        [profile.shopId],
      );
      const attendants = (rows as Record<string, unknown>[]).map((r) => ({
        userId: r.user_id,
        email: r.email,
        displayName: r.display_name,
        createdAt: r.created_at,
      }));
      return jsonResponse(request, { attendants });
    }

    if (url.pathname === "/snapshot" && request.method === "POST") {
      const { userId, profile } = await requireProfile(request);
      const body = (await parseJson(request)) as {
        shopId?: unknown;
        data?: unknown;
      };
      if (
        typeof body.shopId !== "string" ||
        body.shopId.length === 0 ||
        body.shopId.length > 100 ||
        typeof body.data !== "object" ||
        body.data === null
      ) {
        throw new HttpError(400, "invalid_body");
      }
      if (body.shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      const { rows } = await pool.query<{ updated_at: Date }>(
        `insert into public.shop_snapshots (shop_id, data, updated_by, updated_at)
         values ($1, $2, $3, now())
         on conflict (shop_id) do update
           set data = excluded.data, updated_by = excluded.updated_by, updated_at = now()
         returning updated_at`,
        [body.shopId, JSON.stringify(body.data), userId],
      );
      return jsonResponse(
        request,
        { ok: true, shopId: body.shopId, updatedAt: rows[0].updated_at },
        201,
      );
    }

    if (url.pathname === "/snapshot" && request.method === "GET") {
      const { profile } = await requireProfile(request);
      const shopId = url.searchParams.get("shopId");
      if (!shopId) throw new HttpError(400, "shopId_required");
      if (shopId !== profile.shopId) {
        throw new HttpError(403, "shop_mismatch");
      }
      const { rows } = await pool.query(
        "select data, updated_at, updated_by from public.shop_snapshots where shop_id = $1",
        [shopId],
      );
      if (rows.length === 0) {
        return jsonResponse(request, { error: "snapshot_not_found" }, 404);
      }
      return jsonResponse(request, { shopId, ...rows[0] });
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
