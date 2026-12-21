import { attachDatabasePool } from "@neon/functions";
import { createRemoteJWKSet, jwtVerify } from "jose";
import { Pool } from "pg";

// Nerea Shop API on Neon Functions (see neon.ts: functions.api).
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
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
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
  createdBy: string | null;
  createdAt: unknown;
};

async function getProfile(userId: string): Promise<Profile | null> {
  const { rows } = await pool.query(
    "select user_id, email, display_name, role, shop_id, created_by, created_at " +
      "from public.app_users where user_id = $1",
    [userId],
  );
  if (rows.length === 0) return null;
  const r = rows[0] as Record<string, unknown>;
  return {
    userId: r.user_id as string,
    email: r.email as string,
    displayName: (r.display_name as string | null) ?? null,
    role: r.role as string,
    shopId: r.shop_id as string,
    createdBy: (r.created_by as string | null) ?? null,
    createdAt: r.created_at,
  };
}

// Authenticated caller plus their app profile. A Neon Auth user without an
// app_users row has no shop access (403 no_profile).
async function requireProfile(
  request: Request,
): Promise<{ userId: string; profile: Profile }> {
  const userId = await requireUserId(request);
  const profile = await getProfile(userId);
  if (!profile) throw new HttpError(403, "no_profile");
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
        service: "nerea-shop-api",
        routes: [
          "GET /health",
          "POST /auth/register-owner",
          "GET /profile",
          "POST /attendants",
          "GET /attendants",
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
        "select user_id, email, display_name, role, shop_id, created_by, created_at " +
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
