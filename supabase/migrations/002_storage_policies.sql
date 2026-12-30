-- ============================================================================
-- DuitKeluarga - Private Storage Bucket Policies (receipts)
-- Konvensi path objek: <family_id>/<user_id>/<filename>
-- ============================================================================

insert into storage.buckets (id, name, public)
values ('receipts', 'receipts', false)
on conflict (id) do update set public = false;

drop policy if exists "receipts_select_family" on storage.objects;
create policy "receipts_select_family"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] = public.get_my_family_id()::text
  );

drop policy if exists "receipts_insert_family" on storage.objects;
create policy "receipts_insert_family"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] = public.get_my_family_id()::text
  );

drop policy if exists "receipts_update_family" on storage.objects;
create policy "receipts_update_family"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] = public.get_my_family_id()::text
  )
  with check (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] = public.get_my_family_id()::text
  );

drop policy if exists "receipts_delete_family" on storage.objects;
create policy "receipts_delete_family"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] = public.get_my_family_id()::text
  );
