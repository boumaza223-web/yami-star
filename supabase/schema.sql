-- DZ Star / Supabase foundation
-- Run this in the Supabase SQL Editor after creating a project.
-- IMPORTANT: Never put the service_role key in the mobile app or browser.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'مستخدم جديد',
  role text not null default 'user' check (role in ('user','moderator','admin')),
  status text not null default 'active' check (status in ('active','suspended','banned')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  owner_id uuid references public.profiles(id) on delete set null,
  category text not null default 'دردشة',
  notice text not null default '',
  status text not null default 'active' check (status in ('active','hidden','closed')),
  created_at timestamptz not null default now()
);

create table if not exists public.gifts (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  emoji text not null default '🎁',
  price integer not null check (price >= 0),
  is_active boolean not null default true,
  sort_order integer not null default 0
);

create table if not exists public.wallets (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  balance bigint not null default 0 check (balance >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.wallet_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  amount bigint not null check (amount <> 0),
  reason text not null,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.admin_audit_logs (
  id bigint generated always as identity primary key,
  admin_id uuid references public.profiles(id) on delete set null,
  action text not null,
  target_type text,
  target_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin' and status = 'active'
  );
$$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid()
      and role in ('admin','moderator')
      and status = 'active'
  );
$$;

alter table public.profiles enable row level security;
alter table public.rooms enable row level security;
alter table public.gifts enable row level security;
alter table public.wallets enable row level security;
alter table public.wallet_transactions enable row level security;
alter table public.app_settings enable row level security;
alter table public.admin_audit_logs enable row level security;

drop policy if exists "profiles_read_self_or_admin" on public.profiles;
create policy "profiles_read_self_or_admin" on public.profiles
for select to authenticated
using (id = auth.uid() or public.is_admin());

drop policy if exists "profiles_admin_manage" on public.profiles;
create policy "profiles_admin_manage" on public.profiles
for all to authenticated
using (public.is_admin()) with check (public.is_admin());

drop policy if exists "rooms_read_active_or_staff" on public.rooms;
create policy "rooms_read_active_or_staff" on public.rooms
for select to anon, authenticated
using (status = 'active' or public.is_staff());

drop policy if exists "rooms_admin_manage" on public.rooms;
create policy "rooms_admin_manage" on public.rooms
for all to authenticated
using (public.is_admin()) with check (public.is_admin());

drop policy if exists "gifts_read_active" on public.gifts;
create policy "gifts_read_active" on public.gifts
for select to anon, authenticated
using (is_active = true or public.is_admin());

drop policy if exists "gifts_admin_manage" on public.gifts;
create policy "gifts_admin_manage" on public.gifts
for all to authenticated
using (public.is_admin()) with check (public.is_admin());

drop policy if exists "wallets_read_self_or_admin" on public.wallets;
create policy "wallets_read_self_or_admin" on public.wallets
for select to authenticated
using (user_id = auth.uid() or public.is_admin());

drop policy if exists "wallets_admin_manage" on public.wallets;
drop policy if exists "wallets_admin_read" on public.wallets;
create policy "wallets_admin_read" on public.wallets
for select to authenticated
using (public.is_admin());

drop policy if exists "transactions_read_self_or_admin" on public.wallet_transactions;
create policy "transactions_read_self_or_admin" on public.wallet_transactions
for select to authenticated
using (user_id = auth.uid() or public.is_admin());

drop policy if exists "transactions_admin_insert" on public.wallet_transactions;
-- Ledger rows are written only by the audited adjust_wallet_balance() function.

drop policy if exists "settings_read_all" on public.app_settings;
create policy "settings_read_all" on public.app_settings
for select to anon, authenticated
using (true);

drop policy if exists "settings_admin_manage" on public.app_settings;
create policy "settings_admin_manage" on public.app_settings
for all to authenticated
using (public.is_admin()) with check (public.is_admin());

drop policy if exists "audit_admin_read" on public.admin_audit_logs;
create policy "audit_admin_read" on public.admin_audit_logs
for select to authenticated
using (public.is_admin());

drop policy if exists "audit_admin_insert" on public.admin_audit_logs;
create policy "audit_admin_insert" on public.admin_audit_logs
for insert to authenticated
with check (public.is_admin());


-- Safe, atomic, audited balance adjustment. Never edit wallet balances from a client.
create or replace function public.adjust_wallet_balance(
  p_user_id uuid,
  p_amount bigint,
  p_reason text
)
returns bigint
language plpgsql
security definer
set search_path = public
as $
declare
  v_balance bigint;
begin
  if not public.is_admin() then
    raise exception 'not authorized';
  end if;
  if p_amount = 0 or length(trim(coalesce(p_reason, ''))) < 3 then
    raise exception 'invalid adjustment';
  end if;

  insert into public.wallets (user_id, balance)
  values (p_user_id, 0)
  on conflict (user_id) do nothing;

  select balance into v_balance
  from public.wallets
  where user_id = p_user_id
  for update;

  if v_balance + p_amount < 0 then
    raise exception 'insufficient balance';
  end if;

  update public.wallets
  set balance = balance + p_amount, updated_at = now()
  where user_id = p_user_id
  returning balance into v_balance;

  insert into public.wallet_transactions (user_id, amount, reason, created_by)
  values (p_user_id, p_amount, trim(p_reason), auth.uid());

  insert into public.admin_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'wallet_adjustment', 'user', p_user_id::text,
          jsonb_build_object('amount', p_amount, 'reason', trim(p_reason)));

  return v_balance;
end;
$;

revoke all on function public.adjust_wallet_balance(uuid, bigint, text) from public;
grant execute on function public.adjust_wallet_balance(uuid, bigint, text) to authenticated;

-- Create profile and wallet for each newly registered account.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', 'مستخدم جديد'))
  on conflict (id) do nothing;

  insert into public.wallets (user_id, balance)
  values (new.id, 0)
  on conflict (user_id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- After creating your own account, promote ONLY your verified account manually:
-- update public.profiles set role = 'admin' where id = 'YOUR_AUTH_USER_UUID';
-- Do not expose the service_role key. Do not grant admin from client-side code.
