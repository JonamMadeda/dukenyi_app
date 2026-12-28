-- Dukenyi snapshot storage on Neon Postgres.
-- The Flutter app keeps working offline-first (Sembast locally); these
-- tables hold versioned cloud backups pushed by authenticated clients
-- through the Neon Function API. shop_snapshot_versions is append-only
-- (one immutable row per push, retained per the Function's pruning
-- policy); shop_snapshots is just a pointer to the latest version.
create table if not exists public.shop_snapshots (
  shop_id text primary key,
  data jsonb not null,
  updated_by text not null,
  updated_at timestamptz not null default now()
);

alter table public.shop_snapshots
  add column if not exists generation int not null default 1;
alter table public.shop_snapshots
  add column if not exists latest_version_id text;

create table if not exists public.shop_snapshot_versions (
  id text primary key,
  shop_id text not null,
  data jsonb not null,
  data_hash text not null,
  generation int not null default 1,
  schema_version int,
  record_counts jsonb not null default '{}'::jsonb,
  size_bytes bigint not null default 0,
  created_by text not null,
  device_id text,
  created_at timestamptz not null default now()
);

create index if not exists shop_snapshot_versions_shop_created_idx
  on public.shop_snapshot_versions (shop_id, created_at desc);

alter table public.shop_snapshots
  add column if not exists event_seq bigint not null default 0;
alter table public.shop_snapshots
  add column if not exists data_hash text;

-- Append-only replicated shop events (Phase 1 event sync). One row per
-- client-journaled mutation; seq is a global Postgres sequence giving a
-- total order per shop within a generation. Events from a replaced
-- (restored) generation are superseded, never replayed.
create table if not exists public.shop_events (
  seq bigint generated always as identity,
  event_id text primary key,
  shop_id text not null,
  generation int not null default 1,
  type text not null,
  entity_id text not null,
  payload jsonb not null,
  device_id text,
  actor_id text not null,
  client_created_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists shop_events_shop_gen_seq_idx
  on public.shop_events (shop_id, generation, seq);

-- App-level profiles linked to Neon Auth users (JWT `sub` = user_id).
-- role is authoritative for the Flutter UI gate: 'owner' gets the full
-- dashboard, 'attendant' only signs in (accounts are created by an owner
-- through the Function API, never by self sign-up).
create table if not exists public.app_users (
  user_id text primary key,
  email text not null unique,
  display_name text,
  role text not null check (role in ('owner', 'attendant', 'admin')),
  shop_id text not null,
  status text not null default 'active' check (status in ('active', 'suspended')),
  created_by text,
  created_at timestamptz not null default now()
);

-- Suspended users keep their row but requireProfile() rejects them
-- (403 account_suspended) on every endpoint until reactivated.
alter table public.app_users
  add column if not exists status text not null default 'active'
  check (status in ('active', 'suspended'));

-- NOTE: there is deliberately no admin access to shop snapshot data.
-- Admins see platform/account details only (app_users); shop records
-- stay private to their owner/attendants. (The admin_access_log table
-- from an earlier break-glass iteration may still exist in deployed
-- databases; it is no longer read or written by the API.)

-- Keep the role check current on databases created before 'admin' existed.
alter table public.app_users drop constraint if exists app_users_role_check;
alter table public.app_users add constraint app_users_role_check
  check (role in ('owner', 'attendant', 'admin'));

-- Accounts created with a temporary password shared out-of-band (by the
-- platform admin or a shop owner) must set their own password at first
-- sign-in; requireProfile surfaces the flag and only a verified
-- POST /profile/change-password clears it.
alter table public.app_users
  add column if not exists must_change_password boolean not null default false;

-- Security audit trail for account lifecycle events handled by the
-- Function (creation, password changes, suspension, removal, attendant
-- edits). Actor/target are app_users ids; metadata holds non-sensitive
-- detail only (roles, changed field names) -- never passwords.
create table if not exists public.auth_audit_log (
  id bigint generated always as identity primary key,
  actor_id text,
  target_id text,
  action text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists auth_audit_log_created_idx
  on public.auth_audit_log (created_at desc);

-- Fixed-window counters behind enforceRateLimit() for the sensitive
-- unauthenticated/self-service endpoints (admin bootstrap, password
-- change). Rows older than a day are pruned opportunistically.
create table if not exists public.rate_limits (
  key text not null,
  window_start timestamptz not null,
  attempts int not null default 0,
  primary key (key, window_start)
);

-- Normalized shop records (populated by scripts/seed-year-data.mjs with a
-- year of simulated trading; the Flutter app itself reads the snapshot
-- JSON in shop_snapshots, these tables make the data queryable in SQL).
create table if not exists public.products (
  id text primary key,
  name text not null,
  buying_price int not null,
  selling_price int not null,
  quantity int not null,
  low_stock_threshold int not null,
  target_stock_level int
);
alter table public.products
  add column if not exists target_stock_level int;

create table if not exists public.sales (
  id text primary key,
  shop_id text not null,
  created_at timestamptz not null,
  payment_method text not null,
  role text not null,
  voided boolean not null default false,
  voided_at timestamptz,
  total int not null,
  profit int not null
);
alter table public.sales
  add column if not exists operator_id text;
alter table public.sales
  add column if not exists operator_name text;
alter table public.sales
  add column if not exists payment_reference text;
alter table public.sales
  add column if not exists discount_amount int not null default 0;
alter table public.sales
  add column if not exists void_reason text;
alter table public.sales
  add column if not exists voided_by_id text;
alter table public.sales
  add column if not exists voided_by_name text;
alter table public.sales
  add column if not exists voided_by_role text;

create table if not exists public.sale_items (
  sale_id text not null references public.sales(id) on delete cascade,
  line_no int not null,
  product_id text not null,
  product_name text not null,
  quantity int not null,
  buying_price_at_sale int not null,
  selling_price_at_sale int not null,
  discount_amount int not null default 0,
  primary key (sale_id, line_no)
);
alter table public.sale_items
  add column if not exists discount_amount int not null default 0;

create table if not exists public.sale_returns (
  id text primary key,
  sale_id text not null references public.sales(id),
  created_at timestamptz not null,
  refund_method text not null,
  reason text not null,
  actor_id text,
  actor_name text,
  actor_role text not null,
  total_refund int not null
);
create index if not exists sale_returns_sale_created_idx
  on public.sale_returns (sale_id, created_at desc);

create table if not exists public.sale_return_items (
  return_id text not null references public.sale_returns(id) on delete cascade,
  line_no int not null,
  product_id text not null,
  product_name text not null,
  quantity int not null check (quantity > 0),
  refund_amount int not null check (refund_amount >= 0),
  cost_amount int not null check (cost_amount >= 0),
  restocked boolean not null default false,
  primary key (return_id, line_no)
);

create table if not exists public.restocks (
  id text primary key,
  product_id text not null,
  product_name text not null,
  quantity int not null,
  buying_price int not null,
  created_at timestamptz not null,
  actor_role text not null default 'unknown'
);
alter table public.restocks
  add column if not exists actor_role text not null default 'unknown';

create table if not exists public.purchase_orders (
  id text primary key,
  product_id text not null,
  product_name text not null,
  supplier text not null,
  quantity int not null check (quantity > 0),
  received_quantity int not null default 0 check (received_quantity >= 0),
  buying_price int not null check (buying_price >= 0),
  created_at timestamptz not null,
  expected_at timestamptz,
  actor_role text not null default 'unknown'
);

create table if not exists public.expenses (
  id text primary key,
  category text not null,
  description text not null,
  amount int not null,
  expense_date timestamptz not null,
  voided boolean not null default false
);

create table if not exists public.daily_closings (
  id text primary key,
  day date not null,
  recorded_at timestamptz not null,
  expected_cash int not null,
  expected_mpesa int not null,
  actual_cash int not null,
  actual_mpesa int not null
);

create table if not exists public.stock_counts (
  id text primary key,
  counted_at timestamptz not null,
  lines jsonb not null,
  actor_role text not null default 'unknown'
);
alter table public.stock_counts
  add column if not exists actor_role text not null default 'unknown';

create table if not exists public.stock_adjustments (
  id text primary key,
  product_id text not null,
  product_name text not null,
  delta int not null,
  reason text not null,
  adjusted_at timestamptz not null,
  actor_role text not null default 'unknown'
);
alter table public.stock_adjustments
  add column if not exists actor_role text not null default 'unknown';
