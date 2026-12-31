-- ----------------------------------------------------------------------------
-- 003_liability_support.sql
-- Memperbaiki perhitungan saldo akun 'liability' pada view account_balances
-- (sisa hutang positif: expense & transfer keluar menambah hutang,
--  income & transfer masuk mengurangi hutang)
-- dan memastikan kategori '5015' (Cicilan & Utang) tersedia.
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
    case
      when a.account_group = 'liability' then
        coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
        + coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
      else
        coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
        + coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
    end
  )::bigint as net_movement,
  (
    a.initial_balance +
    case
      when a.account_group = 'liability' then
        coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
        + coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
      else
        coalesce(sum(case when t.type = 'income' and t.account_id = a.id then t.amount else 0 end), 0)
        + coalesce(sum(case when t.type = 'transfer' and t.to_account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'expense' and t.account_id = a.id then t.amount else 0 end), 0)
        - coalesce(sum(case when t.type = 'transfer' and t.account_id = a.id then t.amount else 0 end), 0)
    end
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

-- Pastikan kategori 5015 (Cicilan & Utang) tersedia untuk setiap keluarga yang sudah ada
insert into public.categories (family_id, user_id, code, name, type, is_active)
select
  f.id,
  fm.user_id,
  '5015',
  'Cicilan & Utang',
  'expense',
  true
from public.families f
join lateral (
  select m.user_id
  from public.family_members m
  where m.family_id = f.id
  order by case when m.role = 'admin' then 0 else 1 end, m.joined_at asc
  limit 1
) fm on true
where not exists (
  select 1
  from public.categories c
  where c.family_id = f.id
    and c.code = '5015'
);