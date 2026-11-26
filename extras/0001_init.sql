-- =====================================================================
-- 0001_init.sql  |  Water delivery platform, V1 (solo build, Paystack, no OTP)
-- Money = integer KES (whole shillings). Convert to Paystack's unit in ONE place in app code.
-- Customers are guests keyed by phone: they never touch Supabase directly.
-- All customer-facing reads/writes go through Next.js server routes using the
-- service role (which bypasses RLS). NEVER expose the service key to the browser.
-- Staff (admin, dispatcher) use Supabase Auth + the RLS policies below.
-- NOT YET RUN against a database: test on a fresh Supabase project first.
-- =====================================================================

create extension if not exists postgis;
create extension if not exists pgcrypto;

-- ---------- enums ----------
create type staff_role     as enum ('admin', 'dispatcher');
create type product_kind   as enum ('refill_10l', 'refill_20l');
create type order_status   as enum ('pending_payment','placed','confirmed','in_transit','delivered','cancelled','failed');
create type payment_status as enum ('initiated','pending','success','failed','abandoned');
create type payee_kind     as enum ('supplier','rider');

-- ---------- helpers ----------
create or replace function set_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

-- ---------- staff ----------
create table staff_profiles (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  full_name  text not null,
  role       staff_role not null,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function is_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff_profiles where user_id = auth.uid() and active)
$$;

create or replace function is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff_profiles where user_id = auth.uid() and active and role = 'admin')
$$;

-- ---------- zones, catalog, settings ----------
create table zones (
  id               uuid primary key default gen_random_uuid(),
  name             text not null unique,
  delivery_fee_kes int  not null check (delivery_fee_kes >= 0),
  rider_payout_kes int  not null default 0 check (rider_payout_kes >= 0),
  active           boolean not null default true,
  boundary         geography(Polygon, 4326),          -- unused in V1, kept for Phase 2 matching
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create trigger trg_zones_upd before update on zones for each row execute function set_updated_at();

create table products (
  id         uuid primary key default gen_random_uuid(),
  kind       product_kind not null unique,
  name       text not null,
  litres     int  not null check (litres > 0),
  price_kes  int  not null check (price_kes > 0),
  active     boolean not null default true,
  updated_at timestamptz not null default now()
);
create trigger trg_products_upd before update on products for each row execute function set_updated_at();

create table app_settings (
  key        text primary key,
  value      jsonb not null,
  updated_at timestamptz not null default now()
);

-- ---------- customers (guest, phone-keyed) ----------
create table customers (
  id              uuid primary key default gen_random_uuid(),
  phone           text not null unique check (phone ~ '^\+254[17][0-9]{8}$'),
  full_name       text not null,
  language        text not null default 'en' check (language in ('en','sw')),
  consent_at      timestamptz not null,               -- Data Protection Act 2019 consent record
  consent_version text not null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create trigger trg_customers_upd before update on customers for each row execute function set_updated_at();

create table blocked_phones (
  phone      text primary key,
  reason     text,
  created_at timestamptz not null default now()
);

create table addresses (
  id          uuid primary key default gen_random_uuid(),
  customer_id uuid not null references customers(id) on delete cascade,
  label       text,
  zone_id     uuid not null references zones(id),
  landmark    text not null,                           -- informal addresses: landmark text is the real address
  location    geography(Point, 4326),                  -- optional, populated later
  is_default  boolean not null default false,
  created_at  timestamptz not null default now()
);
create index on addresses(customer_id);

-- ---------- suppliers, riders, verification ----------
create table suppliers (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  phone      text not null check (phone ~ '^\+254[17][0-9]{8}$'),
  status     text not null default 'pending' check (status in ('pending','active','suspended')),
  notes      text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger trg_suppliers_upd before update on suppliers for each row execute function set_updated_at();

create table supplier_certifications (
  id            uuid primary key default gen_random_uuid(),
  supplier_id   uuid not null references suppliers(id) on delete cascade,
  scheme        text not null check (scheme in ('standardization_mark','diamond_mark','other')),
  cert_number   text not null,
  issued_on     date,
  expires_on    date not null,
  status        text not null default 'unverified' check (status in ('unverified','verified','rejected')),
  verified_by   uuid references staff_profiles(user_id),
  verified_at   timestamptz,
  checklist     jsonb not null default '{}'::jsonb,    -- seal check, premises visit, cert lookup result, etc.
  evidence_path text,                                  -- storage path to cert photo
  created_at    timestamptz not null default now()
);
create index on supplier_certifications(supplier_id, expires_on);

-- Badge source of truth: a supplier is "verified" only with a verified, unexpired cert.
create view supplier_verified with (security_invoker = true) as
select s.id as supplier_id,
       exists (select 1 from supplier_certifications c
               where c.supplier_id = s.id and c.status = 'verified' and c.expires_on > current_date) as is_verified
from suppliers s;

create table supplier_prices (                         -- what you pay each supplier per product
  supplier_id uuid not null references suppliers(id) on delete cascade,
  product_id  uuid not null references products(id),
  cost_kes    int  not null check (cost_kes >= 0),
  primary key (supplier_id, product_id)
);

create table riders (
  id              uuid primary key default gen_random_uuid(),
  name            text not null,
  phone           text not null check (phone ~ '^\+254[17][0-9]{8}$'),
  vehicle         text not null default 'boda' check (vehicle in ('boda','bowser','other')),
  capacity_litres int,
  status          text not null default 'active' check (status in ('active','suspended')),
  created_at      timestamptz not null default now()
);

create table supplier_zones (
  supplier_id uuid references suppliers(id) on delete cascade,
  zone_id     uuid references zones(id) on delete cascade,
  primary key (supplier_id, zone_id)
);
create table rider_zones (
  rider_id uuid references riders(id) on delete cascade,
  zone_id  uuid references zones(id) on delete cascade,
  primary key (rider_id, zone_id)
);

-- ---------- orders ----------
create table orders (
  id               uuid primary key default gen_random_uuid(),
  public_token     text not null unique default encode(gen_random_bytes(18), 'hex'),  -- unguessable status-page link
  customer_id      uuid not null references customers(id),
  address_id       uuid not null references addresses(id),
  zone_id          uuid not null references zones(id),
  status           order_status not null default 'pending_payment',
  subtotal_kes     int not null check (subtotal_kes >= 0),
  delivery_fee_kes int not null check (delivery_fee_kes >= 0),
  total_kes        int not null check (total_kes > 0),
  check (total_kes = subtotal_kes + delivery_fee_kes),
  rider_payout_kes int not null default 0,             -- snapshot from zone at order time
  gateway_fee_kes  int not null default 0,             -- filled on payment success
  paid_at          timestamptz,
  supplier_id      uuid references suppliers(id),
  rider_id         uuid references riders(id),
  assigned_by      uuid references staff_profiles(user_id),
  assigned_at      timestamptz,
  -- delivery PIN: store HMAC(server_pepper, order_id || pin), never the raw PIN.
  pin_hash         text not null,
  pin_attempts     int  not null default 0,
  pin_locked_until timestamptz,
  pin_verified_at  timestamptz,
  customer_note    text,
  reason_code      text,                               -- cancel / failure reason (structured, for analytics)
  reason_note      text,
  idempotency_key  text unique,                        -- client-generated, stops double-submit
  placed_at        timestamptz,
  confirmed_at     timestamptz,
  in_transit_at    timestamptz,
  delivered_at     timestamptz,
  closed_at        timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create trigger trg_orders_upd before update on orders for each row execute function set_updated_at();
create index on orders(status, created_at desc);
create index on orders(customer_id, created_at desc);
create index on orders(zone_id, created_at desc);

create table order_items (
  id             uuid primary key default gen_random_uuid(),
  order_id       uuid not null references orders(id) on delete cascade,
  product_id     uuid not null references products(id),
  qty            int not null check (qty > 0),
  unit_price_kes int not null check (unit_price_kes >= 0),   -- SNAPSHOT, never join to live price
  unit_cost_kes  int                                          -- snapshot set when supplier is assigned
);
create index on order_items(order_id);

-- ---------- payments ----------
create table payments (
  id              uuid primary key default gen_random_uuid(),
  order_id        uuid not null references orders(id),
  provider        text not null default 'paystack' check (provider in ('paystack','manual')),
  reference       text not null unique,                -- OUR reference, created BEFORE calling Paystack
  provider_txn_id text,
  mpesa_receipt   text,
  amount_kes      int  not null check (amount_kes > 0),
  fee_kes         int,
  status          payment_status not null default 'initiated',
  failure_reason  text,
  needs_review    boolean not null default false,      -- amount mismatch, late payment, double payment
  review_note     text,
  manual_reason   text,                                -- required when provider = 'manual'
  recorded_by     uuid references staff_profiles(user_id),
  raw_initiate    jsonb,
  raw_last        jsonb,
  initiated_at    timestamptz not null default now(),
  confirmed_at    timestamptz,
  check (provider <> 'manual' or (manual_reason is not null and recorded_by is not null))
);
create index on payments(order_id);
create index on payments(status, initiated_at);
-- Hard guarantee: an order can only ever have ONE successful payment.
create unique index one_success_payment_per_order on payments(order_id) where status = 'success';

create table webhook_events (
  id           uuid primary key default gen_random_uuid(),
  provider     text not null,
  event_type   text not null,
  reference    text,
  payload      jsonb not null,
  received_at  timestamptz not null default now(),
  processed_at timestamptz,
  outcome      text,
  error        text,
  unique (provider, event_type, reference)
);

create table refunds (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references orders(id),
  payment_id   uuid references payments(id),
  amount_kes   int  not null check (amount_kes > 0),
  reason       text not null,
  status       text not null default 'requested' check (status in ('requested','paid_out','rejected')),
  payout_ref   text,                                   -- M-Pesa receipt of the manual refund
  created_by   uuid not null references staff_profiles(user_id),
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz
);

-- ---------- bowser quote requests (form only in V1) ----------
create table bowser_requests (
  id            uuid primary key default gen_random_uuid(),
  customer_id   uuid references customers(id),
  phone         text not null,
  full_name     text not null,
  litres        int  not null check (litres > 0),
  zone_id       uuid references zones(id),
  landmark      text not null,
  access_notes  text,
  status        text not null default 'new' check (status in ('new','quoted','accepted','declined','done')),
  quoted_kes    int,
  notes         text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create trigger trg_bowser_upd before update on bowser_requests for each row execute function set_updated_at();

-- ---------- complaints / disputes (D6) ----------
create table disputes (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid references orders(id),
  phone       text,
  category    text not null check (category in ('quality','short_delivery','late','no_show','payment','rider_conduct','other')),
  description text not null,
  status      text not null default 'open' check (status in ('open','investigating','resolved','rejected')),
  resolution  text,
  resolved_by uuid references staff_profiles(user_id),
  created_at  timestamptz not null default now(),
  resolved_at timestamptz
);

-- ---------- payout ledger (what you owe suppliers and riders) ----------
create table payout_ledger (
  id         uuid primary key default gen_random_uuid(),
  order_id   uuid not null references orders(id),
  payee_kind payee_kind not null,
  payee_id   uuid not null,
  amount_kes int  not null check (amount_kes >= 0),
  status     text not null default 'owed' check (status in ('owed','paid')),
  paid_at    timestamptz,
  paid_ref   text,
  created_at timestamptz not null default now(),
  unique (order_id, payee_kind)
);
create index on payout_ledger(payee_kind, payee_id, status);

-- Auto-create ledger rows when an order becomes delivered (idempotent).
create or replace function create_payouts_on_delivery() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_supplier_cost int;
begin
  if new.status = 'delivered' and old.status is distinct from 'delivered' then
    if new.supplier_id is not null then
      select coalesce(sum(qty * coalesce(unit_cost_kes, 0)), 0) into v_supplier_cost
      from order_items where order_id = new.id;
      insert into payout_ledger(order_id, payee_kind, payee_id, amount_kes)
      values (new.id, 'supplier', new.supplier_id, v_supplier_cost)
      on conflict (order_id, payee_kind) do nothing;
    end if;
    if new.rider_id is not null then
      insert into payout_ledger(order_id, payee_kind, payee_id, amount_kes)
      values (new.id, 'rider', new.rider_id, new.rider_payout_kes)
      on conflict (order_id, payee_kind) do nothing;
    end if;
  end if;
  return new;
end $$;
create trigger trg_orders_payouts after update on orders
for each row execute function create_payouts_on_delivery();

-- ---------- audit + analytics ----------
create table audit_log (
  id         bigint generated always as identity primary key,
  actor_id   uuid not null references staff_profiles(user_id),
  action     text not null,                            -- e.g. 'order.assign', 'payment.mark_paid', 'refund.create'
  entity     text not null,
  entity_id  uuid,
  before     jsonb,
  after      jsonb,
  reason     text,
  created_at timestamptz not null default now()
);
create index on audit_log(entity, entity_id);

create table events (
  id          bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  session_id  text,
  name        text not null,                           -- visit, view_catalog, add_to_cart, checkout_start, stk_sent, paid, delivered...
  customer_id uuid,
  order_id    uuid,
  props       jsonb not null default '{}'::jsonb
);
create index on events(name, occurred_at);

-- ---------- core payment function: atomic and idempotent ----------
-- Call ONLY from the server (service role), after signature verification AND a Paystack verify call.
-- Returns: ok | already_processed | unknown_reference | amount_mismatch |
--          paid_but_order_closed | duplicate_payment
create or replace function apply_payment_success(
  p_reference       text,
  p_provider_txn_id text,
  p_receipt         text,
  p_amount_kes      int,
  p_fee_kes         int,
  p_raw             jsonb
) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_pay   payments%rowtype;
  v_order orders%rowtype;
begin
  select * into v_pay from payments where reference = p_reference for update;
  if not found then return 'unknown_reference'; end if;
  if v_pay.status = 'success' then return 'already_processed'; end if;

  if v_pay.amount_kes <> p_amount_kes then
    update payments set needs_review = true, review_note = 'amount_mismatch', raw_last = p_raw
    where id = v_pay.id;
    return 'amount_mismatch';                         -- money may have moved: staff must resolve manually
  end if;

  select * into v_order from orders where id = v_pay.order_id for update;

  begin
    update payments
       set status = 'success', provider_txn_id = p_provider_txn_id, mpesa_receipt = p_receipt,
           fee_kes = p_fee_kes, confirmed_at = now(), raw_last = p_raw
     where id = v_pay.id;
  exception when unique_violation then                 -- order already has a successful payment
    update payments set needs_review = true, review_note = 'duplicate_payment', raw_last = p_raw
    where id = v_pay.id;
    return 'duplicate_payment';                        -- customer paid twice: refund one
  end;

  if v_order.status in ('cancelled','failed') then
    update payments set needs_review = true, review_note = 'paid_but_order_closed' where id = v_pay.id;
    return 'paid_but_order_closed';
  end if;

  update orders
     set paid_at = now(),
         gateway_fee_kes = coalesce(p_fee_kes, 0),
         status    = case when status = 'pending_payment' then 'placed' else status end,
         placed_at = case when status = 'pending_payment' then now() else placed_at end
   where id = v_order.id;
  return 'ok';
end $$;

revoke all on function apply_payment_success(text,text,text,int,int,jsonb) from public, anon, authenticated;
grant execute on function apply_payment_success(text,text,text,int,int,jsonb) to service_role;

-- ---------- reporting views ----------
create view v_order_economics with (security_invoker = true) as
select o.id as order_id, o.created_at, o.zone_id, o.total_kes,
       c.supplier_cost_kes, o.rider_payout_kes, o.gateway_fee_kes,
       o.total_kes - c.supplier_cost_kes - o.rider_payout_kes - o.gateway_fee_kes as margin_kes
from orders o
cross join lateral (
  select coalesce(sum(i.qty * coalesce(i.unit_cost_kes, 0)), 0)::int as supplier_cost_kes
  from order_items i where i.order_id = o.id
) c
where o.status = 'delivered';

create view v_daily_funnel with (security_invoker = true) as
select (occurred_at at time zone 'Africa/Nairobi')::date as day,
       name,
       count(distinct session_id) as sessions
from events group by 1, 2;

-- ---------- RLS ----------
-- Default deny. Customers have NO policies: they only reach data via server routes.
do $$
declare t text;
begin
  foreach t in array array[
    'staff_profiles','zones','products','app_settings','customers','blocked_phones','addresses',
    'suppliers','supplier_certifications','supplier_prices','riders','supplier_zones','rider_zones',
    'orders','order_items','payments','webhook_events','refunds','bowser_requests','disputes',
    'payout_ledger','audit_log','events'
  ] loop
    execute format('alter table %I enable row level security', t);
  end loop;

  -- staff can read everything except webhook_events payloads' writes (read ok)
  foreach t in array array[
    'staff_profiles','zones','products','app_settings','customers','addresses','suppliers',
    'supplier_certifications','supplier_prices','riders','supplier_zones','rider_zones','orders',
    'order_items','payments','refunds','bowser_requests','disputes','payout_ledger','audit_log','events'
  ] loop
    execute format('create policy staff_read on %I for select using (is_staff())', t);
  end loop;

  -- admin-only writes: config, directory, verification, payouts
  foreach t in array array[
    'zones','products','app_settings','suppliers','supplier_certifications','supplier_prices',
    'riders','supplier_zones','rider_zones','payout_ledger','blocked_phones'
  ] loop
    execute format('create policy admin_write on %I for all using (is_admin()) with check (is_admin())', t);
  end loop;
end $$;

create policy admin_read_blocked on blocked_phones for select using (is_admin());

-- dispatcher + admin operational writes
create policy staff_update_orders  on orders          for update using (is_staff()) with check (is_staff());
create policy staff_write_bowser   on bowser_requests for all    using (is_staff()) with check (is_staff());
create policy staff_write_disputes on disputes        for all    using (is_staff()) with check (is_staff());

-- only admins can create/resolve refunds
create policy admin_refunds_ins on refunds for insert with check (is_admin() and created_by = auth.uid());
create policy admin_refunds_upd on refunds for update using (is_admin()) with check (is_admin());

-- audit log: append-only, actor must be the caller
create policy staff_audit_ins on audit_log for insert with check (is_staff() and actor_id = auth.uid());

-- payments, webhook_events, events: no staff write policies. Server (service role) only.
-- Manual mark-as-paid and refund payouts go through server routes that also write audit_log.

-- ---------- seed (PLACEHOLDERS: replace with real numbers) ----------
insert into products (kind, name, litres, price_kes) values
  ('refill_10l', '10L refill', 10, 50),
  ('refill_20l', '20L refill', 20, 100);

insert into app_settings (key, value) values
  ('min_order_kes', '300'::jsonb),                      -- ASSUMPTION from unit-economics model
  ('pin_max_attempts', '5'::jsonb),
  ('pin_lock_minutes', '30'::jsonb),
  ('payment_pending_timeout_minutes', '30'::jsonb),
  ('consent_version', '"2026-11-v1"'::jsonb);
