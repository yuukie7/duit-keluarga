-- ============================================================================
-- DuitKeluarga - Aligned Initial Schema, View, RLS & Family RPC Functions
-- Diselaraskan dengan model Flutter, repository, dan Edge Functions.
-- ============================================================================

create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
-- 1. Tabel Keluarga & Anggota
-- ----------------------------------------------------------------------------
create table if not exists public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  invite_code text not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.family_members (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  display_name text not null default '',
  email text not null default '',
  role text not null default 'member' check (role in ('admin', 'member')),
  joined_at timestamptz not null default now(),
  unique (family_id, user_id),
  unique (user_id)
);

-- Helper non-rekursif untuk policy RLS & nilai default family_id
create or replace function public.get_my_family_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select family_id
  from public.family_members
  where user_id = auth.uid()
  limit 1;
$$;

create or replace function public.is_my_family_admin(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.family_members
    where family_id = p_family_id
      and user_id = auth.uid()
      and role = 'admin'
  );
$$;

-- ----------------------------------------------------------------------------
-- 2. Tabel Akun (Chart of Accounts Keluarga)
-- ----------------------------------------------------------------------------
create table if not exists public.accounts (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null default public.get_my_family_id()
    references public.families (id) on delete cascade,
  user_id uuid default auth.uid()
    references auth.users (id) on delete set null,
  code text not null,
  name text not null,
  account_group text not null default 'asset'
    check (account_group in ('asset', 'liability')),
  sub_group text not null default 'Tunai & Bank',
  initial_balance bigint not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 3. Tabel Kategori
-- ----------------------------------------------------------------------------
create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null default public.get_my_family_id()
    references public.families (id) on delete cascade,
  user_id uuid default auth.uid()
    references auth.users (id) on delete set null,
  code text not null,
  name text not null,
  type text not null check (type in ('income', 'expense')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 4. Tabel Transaksi (Ledger Keluarga)
-- Nama constraint FK disamakan dengan query join PostgREST di Flutter.
-- Catatan: receipt_path & attachment_url keduanya dipertahankan sementara
-- sampai seluruh alur baca/tulis disatukan ke satu kolom.
-- ----------------------------------------------------------------------------
create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null default public.get_my_family_id()
    references public.families (id) on delete cascade,
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  type text not null check (type in ('income', 'expense', 'transfer')),
  amount bigint not null check (amount > 0),
  account_id uuid not null,
  to_account_id uuid,
  category_id uuid references public.categories (id) on delete set null,
  merchant text,
  note text,
  transaction_date date not null default current_date,
  input_method text not null default 'manual'
    check (input_method in ('manual', 'chat', 'receipt', 'voice', 'recurring')),
  confidence numeric(4, 3)
    check (confidence is null or (confidence >= 0 and confidence <= 1)),
  status text not null default 'confirmed'
    check (status in ('confirmed', 'pending_review', 'needs_clarification')),
  receipt_path text,
  attachment_url text,
  created_at timestamptz not null default now(),
  constraint transactions_account_id_fkey
    foreign key (account_id) references public.accounts (id) on delete restrict,
  constraint transactions_to_account_id_fkey
    foreign key (to_account_id) references public.accounts (id) on delete restrict
);

-- ----------------------------------------------------------------------------
-- 5. Index Performa
-- ----------------------------------------------------------------------------
create index if not exists idx_family_members_family
  on public.family_members (family_id);
create index if not exists idx_accounts_family_code
  on public.accounts (family_id, code);
create index if not exists idx_categories_family_code
  on public.categories (family_id, code);
create index if not exists idx_transactions_family_date
  on public.transactions (family_id, transaction_date desc);
create index if not exists idx_transactions_account
  on public.transactions (account_id);
create index if not exists idx_transactions_to_account
  on public.transactions (to_account_id);
create index if not exists idx_transactions_category
  on public.transactions (category_id);

-- ----------------------------------------------------------------------------
-- 6. View Saldo Akun (account_balances)
-- Transfer tidak dihitung pengeluaran; hanya transaksi 'confirmed' yang dihitung.
-- ----------------------------------------------------------------------------
create or replace view public.account_balances
with (security_invoker = true)
as
select
  a.id,
  a.user_id,
  a.family_id,
  a.code,
  a.name,
  a.account_group,
  a.sub_group,
  a.initial_balance,
  (
    coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
    + coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
    - coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
    - coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
  )::bigint as net_movement,
  (
    a.initial_balance
    + coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
    + coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
    - coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
    - coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
  )::bigint as current_balance,
  a.is_active
from public.accounts a
left join public.transactions t
  on (t.account_id = a.id or t.to_account_id = a.id)
 and t.status = 'confirmed'
group by
  a.id,
  a.user_id,
  a.family_id,
  a.code,
  a.name,
  a.account_group,
  a.sub_group,
  a.initial_balance,
  a.is_active;

-- ----------------------------------------------------------------------------
-- 7. Row Level Security (RLS)
-- ----------------------------------------------------------------------------
alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.accounts enable row level security;
alter table public.categories enable row level security;
alter table public.transactions enable row level security;

drop policy if exists "families_select_member" on public.families;
create policy "families_select_member"
  on public.families for select
  to authenticated
  using (id = public.get_my_family_id());

drop policy if exists "families_insert_auth" on public.families;
create policy "families_insert_auth"
  on public.families for insert
  to authenticated
  with check (auth.uid() is not null);

drop policy if exists "families_update_admin" on public.families;
create policy "families_update_admin"
  on public.families for update
  to authenticated
  using (public.is_my_family_admin(id))
  with check (public.is_my_family_admin(id));

drop policy if exists "family_members_select_same_family" on public.family_members;
create policy "family_members_select_same_family"
  on public.family_members for select
  to authenticated
  using (family_id = public.get_my_family_id() or user_id = auth.uid());

drop policy if exists "accounts_all_family" on public.accounts;
create policy "accounts_all_family"
  on public.accounts for all
  to authenticated
  using (family_id = public.get_my_family_id())
  with check (family_id = public.get_my_family_id());

drop policy if exists "categories_all_family" on public.categories;
create policy "categories_all_family"
  on public.categories for all
  to authenticated
  using (family_id = public.get_my_family_id())
  with check (family_id = public.get_my_family_id());

drop policy if exists "transactions_all_family" on public.transactions;
create policy "transactions_all_family"
  on public.transactions for all
  to authenticated
  using (family_id = public.get_my_family_id())
  with check (family_id = public.get_my_family_id());

-- ----------------------------------------------------------------------------
-- 8. RPC Functions Manajemen Keluarga (FamilyRepository)
-- ----------------------------------------------------------------------------
create or replace function public.update_my_display_name(p_display_name text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := trim(coalesce(p_display_name, ''));
begin
  if auth.uid() is null then
    raise exception 'Harus login terlebih dahulu';
  end if;
  if v_name = '' then
    raise exception 'Nama tampilan tidak boleh kosong';
  end if;

  update public.family_members
  set display_name = v_name
  where user_id = auth.uid();
end;
$$;

create or replace function public.regenerate_family_invite_code()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_family_id uuid := public.get_my_family_id();
  v_new_code text;
  v_exists boolean;
begin
  if v_family_id is null or not public.is_my_family_admin(v_family_id) then
    raise exception 'Hanya admin keluarga yang dapat memperbarui kode undangan';
  end if;

  loop
    v_new_code := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    select exists (
      select 1 from public.families where invite_code = v_new_code
    ) into v_exists;
    exit when not v_exists;
  end loop;

  update public.families
  set invite_code = v_new_code
  where id = v_family_id;

  return v_new_code;
end;
$$;

create or replace function public.join_family_by_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_code text := upper(trim(coalesce(p_code, '')));
  v_family public.families%rowtype;
  v_current public.family_members%rowtype;
  v_other_members integer;
  v_other_admins integer;
  v_email text;
  v_display_name text;
begin
  if v_uid is null then
    raise exception 'Harus login terlebih dahulu';
  end if;
  if v_code = '' then
    raise exception 'Kode undangan tidak boleh kosong';
  end if;

  select * into v_family
  from public.families
  where upper(invite_code) = v_code
  limit 1;

  if not found then
    raise exception 'Kode undangan tidak ditemukan';
  end if;

  select * into v_current
  from public.family_members
  where user_id = v_uid
  limit 1;

  if found and v_current.family_id = v_family.id then
    return jsonb_build_object(
      'family_id', v_family.id,
      'family_name', v_family.name,
      'already_member', true
    );
  end if;

  if found and v_current.role = 'admin' then
    select count(*) into v_other_members
    from public.family_members
    where family_id = v_current.family_id and user_id <> v_uid;

    select count(*) into v_other_admins
    from public.family_members
    where family_id = v_current.family_id and user_id <> v_uid and role = 'admin';

    if v_other_members > 0 and v_other_admins = 0 then
      raise exception 'Angkat admin lain terlebih dahulu sebelum pindah keluarga';
    end if;
  end if;

  select
    coalesce(u.email, ''),
    coalesce(
      nullif(trim(u.raw_user_meta_data ->> 'display_name'), ''),
      split_part(coalesce(u.email, 'anggota'), '@', 1)
    )
  into v_email, v_display_name
  from auth.users u
  where u.id = v_uid;

  delete from public.family_members where user_id = v_uid;

  insert into public.family_members (family_id, user_id, display_name, email, role)
  values (v_family.id, v_uid, coalesce(v_display_name, 'Anggota'), coalesce(v_email, ''), 'member');

  return jsonb_build_object(
    'family_id', v_family.id,
    'family_name', v_family.name,
    'already_member', false
  );
end;
$$;

create or replace function public.update_family_member_role(
  p_member_id uuid,
  p_role text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_target public.family_members%rowtype;
  v_admin_count integer;
begin
  if p_role not in ('admin', 'member') then
    raise exception 'Role tidak valid';
  end if;

  select * into v_target
  from public.family_members
  where id = p_member_id;

  if not found then
    raise exception 'Anggota tidak ditemukan';
  end if;

  if not public.is_my_family_admin(v_target.family_id) then
    raise exception 'Hanya admin keluarga yang dapat mengubah role';
  end if;

  if v_target.role = 'admin' and p_role = 'member' then
    select count(*) into v_admin_count
    from public.family_members
    where family_id = v_target.family_id and role = 'admin';
    if v_admin_count <= 1 then
      raise exception 'Tidak dapat menurunkan admin terakhir di keluarga';
    end if;
  end if;

  update public.family_members
  set role = p_role
  where id = p_member_id;
end;
$$;

create or replace function public.remove_family_member(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_target public.family_members%rowtype;
begin
  select * into v_target
  from public.family_members
  where id = p_member_id;

  if not found then
    raise exception 'Anggota tidak ditemukan';
  end if;

  if not public.is_my_family_admin(v_target.family_id) then
    raise exception 'Hanya admin keluarga yang dapat mengeluarkan anggota';
  end if;

  if v_target.user_id = auth.uid() then
    raise exception 'Gunakan fungsi keluar keluarga untuk menghapus diri sendiri';
  end if;

  delete from public.family_members where id = p_member_id;
end;
$$;

create or replace function public.leave_family()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_me public.family_members%rowtype;
  v_other_members integer;
  v_other_admins integer;
begin
  if v_uid is null then
    raise exception 'Harus login terlebih dahulu';
  end if;

  select * into v_me
  from public.family_members
  where user_id = v_uid
  limit 1;

  if not found then
    raise exception 'Anda belum tergabung dalam keluarga mana pun';
  end if;

  if v_me.role = 'admin' then
    select count(*) into v_other_members
    from public.family_members
    where family_id = v_me.family_id and user_id <> v_uid;

    select count(*) into v_other_admins
    from public.family_members
    where family_id = v_me.family_id and user_id <> v_uid and role = 'admin';

    if v_other_members > 0 and v_other_admins = 0 then
      raise exception 'Angkat admin lain terlebih dahulu sebelum keluar dari keluarga';
    end if;
  end if;

  delete from public.family_members where id = v_me.id;
end;
$$;

-- ----------------------------------------------------------------------------
-- 9. Hak Akses Schema, Fungsi RPC, dan Edge Functions (service_role)
-- ----------------------------------------------------------------------------
revoke all on function public.get_my_family_id() from public;
revoke all on function public.is_my_family_admin(uuid) from public;
revoke all on function public.update_my_display_name(text) from public;
revoke all on function public.regenerate_family_invite_code() from public;
revoke all on function public.join_family_by_code(text) from public;
revoke all on function public.update_family_member_role(uuid, text) from public;
revoke all on function public.remove_family_member(uuid) from public;
revoke all on function public.leave_family() from public;

grant execute on function public.get_my_family_id() to authenticated, service_role;
grant execute on function public.is_my_family_admin(uuid) to authenticated, service_role;
grant execute on function public.update_my_display_name(text) to authenticated, service_role;
grant execute on function public.regenerate_family_invite_code() to authenticated, service_role;
grant execute on function public.join_family_by_code(text) to authenticated, service_role;
grant execute on function public.update_family_member_role(uuid, text) to authenticated, service_role;
grant execute on function public.remove_family_member(uuid) to authenticated, service_role;
grant execute on function public.leave_family() to authenticated, service_role;

grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all routines in schema public to service_role;
