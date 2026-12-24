-- 다른 소대·중대 간부도 상점·벌점 주기 (다시 실행해도 안전)
create or replace function private.is_officer() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.members m where m.user_id=(select auth.uid()) and m.approved and not m.blocked and m.role in ('admin','officer','plt_officer'))
$$;
revoke execute on function private.is_officer() from public, anon;
grant execute on function private.is_officer() to authenticated;

drop policy if exists records_ins on public.records;
create policy records_ins on public.records for insert to authenticated with check (
  private.can_edit_person(person_id) or (private.is_officer() and created_by = (select auth.uid())));

drop policy if exists records_read on public.records;
create policy records_read on public.records for select to authenticated using (
  private.can_read_person(person_id) or (created_by = (select auth.uid()) and private.is_officer()));

drop policy if exists records_upd on public.records;
create policy records_upd on public.records for update to authenticated
  using (private.can_edit_person(person_id) or (created_by = (select auth.uid()) and private.is_officer()))
  with check (private.can_edit_person(person_id) or (created_by = (select auth.uid()) and private.is_officer()));

drop policy if exists records_del on public.records;
create policy records_del on public.records for delete to authenticated using (
  private.can_edit_person(person_id) or (created_by = (select auth.uid()) and private.is_officer()));

create or replace function public.search_people(q text)
returns table(id uuid, name text, rank text, plt text, unit_id uuid, unit_name text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_officer() then raise exception '간부만 찾을 수 있어요.'; end if;
  if length(coalesce(trim(q),'')) < 1 then return; end if;
  return query select p.id, p.name, p.rank, p.plt, p.unit_id, u.name
    from public.people p join public.units u on u.id = p.unit_id
    where p.active is not false and p.name like '%' || trim(q) || '%'
    order by u.name, p.plt, p.name limit 30;
end $$;
revoke execute on function public.search_people(text) from public, anon;
grant execute on function public.search_people(text) to authenticated;
