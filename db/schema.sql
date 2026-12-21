-- Dukenyi snapshot storage on Neon Postgres.
-- The Flutter app keeps working offline-first (Sembast locally); this table
-- holds the latest shop snapshot pushed by an authenticated client through
-- the Neon Function API. One row per shop.
create table if not exists public.shop_snapshots (
  shop_id text primary key,
  data jsonb not null,
  updated_by text not null,
  updated_at timestamptz not null default now()
);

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

-- Break-glass audit trail: every admin access to a shop's snapshot
-- data (POST /admin/shop-access) is recorded here with the reason.
create table if not exists public.admin_access_log (
  id bigserial primary key,
  admin_user_id text not null,
  admin_email text not null,
  shop_id text not null,
  reason text not null,
  accessed_at timestamptz not null default now()
);

-- Keep the role check current on databases created before 'admin' existed.
alter table public.app_users drop constraint if exists app_users_role_check;
alter table public.app_users add constraint app_users_role_check
  check (role in ('owner', 'attendant', 'admin'));

-- Normalized shop records (populated by scripts/seed-year-data.mjs with a
-- year of simulated trading; the Flutter app itself reads the snapshot
-- JSON in shop_snapshots, these tables make the data queryable in SQL).
create table if not exists public.products (
  id text primary key,
  name text not null,
  buying_price int not null,
  selling_price int not null,
  quantity int not null,
  low_stock_threshold int not null
);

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

create table if not exists public.sale_items (
  sale_id text not null references public.sales(id) on delete cascade,
  line_no int not null,
  product_id text not null,
  product_name text not null,
  quantity int not null,
  buying_price_at_sale int not null,
  selling_price_at_sale int not null,
  primary key (sale_id, line_no)
);

create table if not exists public.restocks (
  id text primary key,
  product_id text not null,
  product_name text not null,
  quantity int not null,
  buying_price int not null,
  created_at timestamptz not null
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
  lines jsonb not null
);

create table if not exists public.stock_adjustments (
  id text primary key,
  product_id text not null,
  product_name text not null,
  delta int not null,
  reason text not null,
  adjusted_at timestamptz not null
);
