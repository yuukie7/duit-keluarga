-- ----------------------------------------------------------------------------
-- 003_liability_support.sql
-- Disesuaikan dengan definisi view public.account_balances produksi (12 kolom,
-- security_invoker=true, filter t.family_id = a.family_id, tanpa net_movement).
-- Konvensi saldo hutang ('liability') positif:
--   expense & transfer keluar menambah hutang,
--   income & transfer masuk mengurangi hutang.
-- ----------------------------------------------------------------------------
create or replace view public.account_balances
with (security_invoker = true)
as
select
  a.id,
  a.user_id,
  a.code,
  a.name,
  a.account_group,
  a.sub_group,
  a.initial_balance,
  a.is_active,
  a.created_at,
  a.updated_at,
  a.family_id,
  (
    a.initial_balance::numeric + coalesce(
      sum(
        case
          when a.account_group = 'liability' then
            case
              when t.status = 'confirmed'::text and t.type = 'expense'::text and t.account_id = a.id then t.amount
              else 0::bigint
            end
            + case
              when t.status = 'confirmed'::text and t.type = 'transfer'::text and t.account_id = a.id then t.amount
              else 0::bigint
            end
            - case
              when t.status = 'confirmed'::text and t.type = 'income'::text and t.account_id = a.id then t.amount
              else 0::bigint
            end
            - case
              when t.status = 'confirmed'::text and t.type = 'transfer'::text and t.to_account_id = a.id then t.amount
              else 0::bigint
            end
          else
            case
              when t.status = 'confirmed'::text and t.type = 'income'::text and t.account_id = a.id then t.amount
              else 0::bigint
            end
            - case
              when t.status = 'confirmed'::text and t.type = 'expense'::text and t.account_id = a.id then t.amount
              else 0::bigint
            end
            - case
              when t.status = 'confirmed'::text and t.type = 'transfer'::text and t.account_id = a.id then t.amount
              else 0::bigint
            end
            + case
              when t.status = 'confirmed'::text and t.type = 'transfer'::text and t.to_account_id = a.id then t.amount
              else 0::bigint
            end
        end
      ),
      0::numeric
    )
  )::bigint as current_balance
from public.accounts a
left join public.transactions t
  on t.family_id = a.family_id
 and (t.account_id = a.id or t.to_account_id = a.id)
group by a.id;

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
)
on conflict do nothing;