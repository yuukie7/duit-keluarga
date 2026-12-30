-- ============================================================================
-- DuitKeluarga - Initial Schema & RLS (Multi-User Family Ledger)
-- ============================================================================

create extension if not exists pgcrypto;

-- 1. Tabel Keluarga & Anggota
create table if not exists public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  invite_code text not null unique,
  created_by uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.family_members (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'member' check (role in ('admin', 'member')),
  joined_at timestamptz not null default now(),
  unique (family_id, user_id)
);

-- Helper non-rekursif untuk mengambil family_id user aktif di policy RLS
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

-- 2. Tabel Akun (Aset & Kewajiban / Chart of Accounts)
create table if not exists public.accounts (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  code text,
  name text not null,
  type text not null default 'bank'
    check (type in ('cash', 'bank', 'ewallet', 'savings', 'investment', 'liability', 'other')),
  opening_balance bigint not null default 0,
  created_at timestamptz not null default now()
);

-- 3. Tabel Kategori & Subkategori (parent_id opsional)
create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  parent_id uuid references public.categories (id) on delete set null,
  code text,
  name text not null,
  type text not null check (type in ('income', 'expense')),
  icon text,
  created_at timestamptz not null default now()
);

-- 4. Tabel Transaksi (Ledger Keluarga)
create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  type text not null check (type in ('income', 'expense', 'transfer')),
  amount bigint not null check (amount > 0),
  account_id uuid not null references public.accounts (id) on delete restrict,
  to_account_id uuid references public.accounts (id) on delete restrict,
  category_id uuid references public.categories (id) on delete set null,
  subcategory_id uuid references public.categories (id) on delete set null,
  transaction_date date not null default current_date,
  merchant text,
  note text,
  attachment_url text,
  input_method text not null default 'manual'
    check (input_method in ('chat', 'receipt', 'manual', 'voice', 'recurring')),
  ai_confidence numeric(4, 3)
    check (ai_confidence is null or (ai_confidence >= 0 and ai_confidence <= 1)),
  status text not null default 'confirmed'
    check (status in ('confirmed', 'pending_review')),
  created_at timestamptz not null default now()
);

-- 5. Index Performa
create index if not exists idx_family_members_user
  on public.family_members (user_id);
create index if not exists idx_family_members_family
  on public.family_members (family_id);
create index if not exists idx_accounts_family
  on public.accounts (family_id);
create index if not exists idx_categories_family
  on public.categories (family_id);
create index if not exists idx_transactions_family_date
  on public.transactions (family_id, transaction_date desc);
create index if not exists idx_transactions_account
  on public.transactions (account_id);
create index if not exists idx_transactions_to_account
  on public.transactions (to_account_id);

-- 6. View Saldo Akun (transfer tidak dihitung pengeluaran)
create or replace view public.account_balances
with (security_invoker = true)
as
select
  a.id as account_id,
  a.family_id,
  a.code as account_code,
  a.name as account_name,
  a.type as account_type,
  a.opening_balance,
  a.opening_balance
    + coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
    + coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
    - coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
    - coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
    as current_balance
from public.accounts a
left join public.transactions t
  on t.account_id = a.id or t.to_account_id = a.id
group by a.id, a.family_id, a.code, a.name, a.type, a.opening_balance;

-- 7. Row Level Security (RLS)
alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.accounts enable row level security;
alter table public.categories enable row level security;
alter table public.transactions enable row level security;

drop policy if exists "families_select_member" on public.families;
create policy "families_select_member"
  on public.families for select
  to authenticated
  using (id = public.get_my_family_id() or created_by = auth.uid());

drop policy if exists "families_insert_auth" on public.families;
create policy "families_insert_auth"
  on public.families for insert
  to authenticated
  with check (auth.uid() = created_by);

drop policy if exists "families_update_creator" on public.families;
create policy "families_update_creator"
  on public.families for update
  to authenticated
  using (created_by = auth.uid())
  with check (created_by = auth.uid());

drop policy if exists "family_members_select_same_family" on public.family_members;
create policy "family_members_select_same_family"
  on public.family_members for select
  to authenticated
  using (family_id = public.get_my_family_id() or user_id = auth.uid());

drop policy if exists "family_members_insert_self" on public.family_members;
create policy "family_members_insert_self"
  on public.family_members for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "family_members_delete_self" on public.family_members;
create policy "family_members_delete_self"
  on public.family_members for delete
  to authenticated
  using (auth.uid() = user_id);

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

-- 8. Grant Permissions untuk Edge Functions (service_role)
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all routines in schema public to service_role;
