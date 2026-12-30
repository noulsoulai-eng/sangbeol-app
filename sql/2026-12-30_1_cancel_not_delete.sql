-- 상벌점을 지우지 않고 '취소됨'으로 남기기 (2026-12-26)
-- 새 index.html과 같은 때에 올려야 해요. 이것만 먼저 올리면 옛 화면의 삭제 버튼이 동작하지 않아요.
begin;

-- 1. 남길 내용 ----------------------------------------------------------------
-- canceled_by/deleted_by에 일부러 외래키를 걸지 않음: 계정을 지워도 누가 했는지 남아야 함.
alter table public.records
  add column canceled_at timestamptz,
  add column canceled_by uuid,
  add column canceled_name text not null default '',
  add column canceled_with_person boolean not null default false;
alter table public.people
  add column deleted_at timestamptz,
  add column deleted_by uuid,
  add column deleted_name text not null default '';

-- 기록이나 신청이 남은 사람은 어떤 길로도 행을 지울 수 없게 함 (전에는 함께 지워졌음)
alter table public.records drop constraint records_person_id_fkey,
  add constraint records_person_id_fkey foreign key (person_id) references public.people(id) on delete restrict;
alter table public.requests drop constraint requests_person_id_fkey,
  add constraint requests_person_id_fkey foreign key (person_id) references public.people(id) on delete restrict;

-- 2. 도우미 -------------------------------------------------------------------
create or replace function private.person_live(pid uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists(select 1 from public.people p where p.id = pid and p.deleted_at is null)
$$;
create or replace function private.person_empty(pid uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select not exists(select 1 from public.records r where r.person_id = pid)
     and not exists(select 1 from public.requests q where q.person_id = pid)
     and not exists(select 1 from public.members m where m.person_id = pid)
$$;
revoke all on function private.person_live(uuid), private.person_empty(uuid) from public;
grant execute on function private.person_live(uuid), private.person_empty(uuid) to authenticated;

-- 3. 바로 지우는 길 막기 --------------------------------------------------------
drop policy records_del on public.records;
revoke delete, truncate on public.records from anon, authenticated;
-- 방금 잘못 넣은 빈 인원만 행째로 지울 수 있음 ('여러 명 추가'의 되돌리기)
drop policy people_del on public.people;
create policy people_del on public.people for delete to authenticated
  using (private.can_edit_target(unit_id, plt) and private.person_empty(id));
-- 명단에서 지운 사람의 신청은 신청함에서 빠졌다가, 사람을 되돌리면 다시 보임
alter policy requests_read on public.requests using (
  private.person_live(person_id) and (
    requester = (select auth.uid()) or approver = (select auth.uid()) or given_by = (select auth.uid())
    or give_target = (select auth.uid()) or private.is_admin()
    or exists (select 1 from public.members m where m.user_id = (select auth.uid()) and m.approved and not m.blocked
               and m.role = 'soldier' and m.person_id = requests.person_id)));

-- 4. 취소 표시는 아래 함수로만 바뀌게 하기 ----------------------------------------
create or replace function private.keep_created() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if coalesce(current_setting('app.cancel', true), '') <> '1' then
    if (new.canceled_at, new.canceled_by, new.canceled_name, new.canceled_with_person)
       is distinct from (old.canceled_at, old.canceled_by, old.canceled_name, old.canceled_with_person) then
      raise exception '취소 표시는 직접 바꿀 수 없어요.';
    end if;
    if old.canceled_at is not null
       and (new.person_id, new.type, new.label, new.pts, new.reason, new.date, new.category)
           is distinct from (old.person_id, old.type, old.label, old.pts, old.reason, old.date, old.category) then
      raise exception '취소된 기록은 고칠 수 없어요. 먼저 되돌려 주세요.';
    end if;
  end if;
  if not private.is_admin() and (new.type is distinct from old.type or new.pts is distinct from old.pts or new.person_id is distinct from old.person_id) then
    raise exception '승인된 기록의 점수·구분·사람은 관리자만 고칠 수 있어요.';
  end if;
  new.created_by := old.created_by; new.created_name := old.created_name; new.by_name := old.by_name; new.approved_name := old.approved_name;
  return new;
end $$;

create or replace function private.guard_people() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if coalesce(current_setting('app.cancel', true), '') = '1' then return new; end if;
  if tg_op = 'INSERT' then
    new.deleted_at := null; new.deleted_by := null; new.deleted_name := '';
  elsif (new.deleted_at, new.deleted_by, new.deleted_name) is distinct from (old.deleted_at, old.deleted_by, old.deleted_name) then
    raise exception '명단 삭제 표시는 직접 바꿀 수 없어요.';
  elsif old.deleted_at is not null then
    raise exception '명단에서 지운 인원이에요. 먼저 되돌려 주세요.';
  end if;
  return new;
end $$;
create trigger people_guard before insert or update on public.people
  for each row execute function private.guard_people();

-- 명단에서 지운 사람에게는 새 부여·승인이 안 되게 함.
-- for share: 삭제와 승인이 같은 순간에 겹쳐도 살아 있는 기록이 남지 않음.
create or replace function private.require_live_person() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  perform 1 from public.people p where p.id = new.person_id and p.deleted_at is null for share;
  if not found then raise exception '명단에서 지운 인원이에요. 먼저 되돌려 주세요.'; end if;
  return new;
end $$;
create trigger records_live_person before insert on public.records
  for each row execute function private.require_live_person();
create trigger requests_live_person before insert or update of status, approver on public.requests
  for each row execute function private.require_live_person();

-- 취소된 기록은 '승인 되돌리기(undo_decide)'로도 지워지지 않음
create or replace function private.keep_canceled() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is not null and old.canceled_at is not null then raise exception '이미 취소된 기록이에요. 먼저 되돌려 주세요.'; end if;
  return old;
end $$;
create trigger records_keep_canceled before delete on public.records
  for each row execute function private.keep_canceled();

-- 5. 취소와 되돌리기 ------------------------------------------------------------
-- 권한은 지금까지의 삭제 권한과 같음: 관리자, 같은 중대 간부, 그 기록을 준 간부.
create or replace function private.my_name() returns text
language sql stable security definer set search_path to '' as $$
  select trim(coalesce(m.rank,'') || ' ' || coalesce(m.display_name,'')) from public.members m where m.user_id = (select auth.uid())
$$;
revoke all on function private.my_name() from public;

create or replace function public.cancel_record(rec uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare r public.records;
begin
  if not private.is_officer() then raise exception '간부만 기록을 취소할 수 있어요.'; end if;
  select * into r from public.records where id = rec for update;
  if r.id is null then raise exception '기록을 찾지 못했어요.'; end if;
  if not (private.can_edit_person(r.person_id) or coalesce(r.created_by = auth.uid(), false)) then
    raise exception '이 기록은 내가 취소할 수 없어요.'; end if;
  if r.canceled_at is not null then raise exception '이미 취소된 기록이에요.'; end if;
  perform set_config('app.cancel','1',true);
  update public.records set canceled_at = now(), canceled_by = auth.uid(), canceled_name = coalesce(private.my_name(),''), canceled_with_person = false where id = rec;
  perform set_config('app.cancel','',true);
end $$;

create or replace function public.restore_record(rec uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare r public.records;
begin
  if not private.is_officer() then raise exception '간부만 기록을 되돌릴 수 있어요.'; end if;
  select * into r from public.records where id = rec for update;
  if r.id is null then raise exception '기록을 찾지 못했어요.'; end if;
  if not (private.can_edit_person(r.person_id) or coalesce(r.created_by = auth.uid(), false)) then
    raise exception '이 기록은 내가 되돌릴 수 없어요.'; end if;
  if r.canceled_at is null then raise exception '이미 되돌린 기록이에요.'; end if;
  if not private.person_live(r.person_id) then raise exception '명단에서 지운 인원이에요. 먼저 되돌려 주세요.'; end if;
  perform set_config('app.cancel','1',true);
  update public.records set canceled_at = null, canceled_by = null, canceled_name = '', canceled_with_person = false where id = rec;
  perform set_config('app.cancel','',true);
end $$;

-- 사람을 지우면 명단에서만 빠지고, 살아 있던 기록은 함께 취소됨. 되돌리면 그때 취소된 기록만 살아남.
create or replace function public.delete_person(person uuid) returns integer
language plpgsql security definer set search_path to '' as $$
declare p public.people; nm text; n int;
begin
  select * into p from public.people where id = person for update;
  if p.id is null then raise exception '명단에서 찾지 못했어요.'; end if;
  if not private.can_edit_target(p.unit_id, p.plt) then raise exception '소속 중대 명단만 지울 수 있어요.'; end if;
  if p.deleted_at is not null then raise exception '이미 명단에서 지운 인원이에요.'; end if;
  nm := coalesce(private.my_name(),'');
  perform set_config('app.cancel','1',true);
  update public.people set deleted_at = now(), deleted_by = auth.uid(), deleted_name = nm where id = person;
  update public.records set canceled_at = now(), canceled_by = auth.uid(), canceled_name = nm, canceled_with_person = true
    where person_id = person and canceled_at is null;
  get diagnostics n = row_count;
  perform set_config('app.cancel','',true);
  return n;
end $$;

create or replace function public.restore_person(person uuid) returns integer
language plpgsql security definer set search_path to '' as $$
declare p public.people; n int;
begin
  select * into p from public.people where id = person for update;
  if p.id is null then raise exception '명단에서 찾지 못했어요.'; end if;
  if not private.can_edit_target(p.unit_id, p.plt) then raise exception '소속 중대 명단만 되돌릴 수 있어요.'; end if;
  if p.deleted_at is null then raise exception '이미 명단에 되돌린 인원이에요.'; end if;
  perform set_config('app.cancel','1',true);
  update public.people set deleted_at = null, deleted_by = null, deleted_name = '' where id = person;
  update public.records set canceled_at = null, canceled_by = null, canceled_name = '', canceled_with_person = false
    where person_id = person and canceled_with_person;
  get diagnostics n = row_count;
  perform set_config('app.cancel','',true);
  return n;
end $$;
revoke all on function public.cancel_record(uuid), public.restore_record(uuid), public.delete_person(uuid), public.restore_person(uuid) from public, anon;
grant execute on function public.cancel_record(uuid), public.restore_record(uuid), public.delete_person(uuid), public.restore_person(uuid) to authenticated;

-- 6. 명단에서 지운 사람은 찾기·가입 연결에서도 빼기 (12-26 서버 함수에 한 줄씩만 더함) ----
create or replace function public.search_people(q text)
returns table(id uuid, name text, rank text, plt text, unit_id uuid, unit_name text)
language plpgsql stable security definer set search_path to '' as $$
begin
  if not private.is_officer() then raise exception '간부만 찾을 수 있어요.'; end if;
  if length(coalesce(trim(q),'')) < 1 then return; end if;
  return query select p.id, p.name, p.rank, p.plt, p.unit_id, u.name
    from public.people p join public.units u on u.id = p.unit_id
    where p.active is not false and p.deleted_at is null and p.name like '%' || trim(q) || '%'
    order by u.name, p.plt, p.name limit 30;
end $$;

create or replace function private.guard_member_person() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if new.person_id is not null and new.person_id is distinct from old.person_id and not private.person_live(new.person_id) then
    raise exception '명단에서 지운 인원이에요. 먼저 되돌려 주세요.'; end if;
  return new;
end $$;
create trigger members_live_person before update of person_id on public.members
  for each row execute function private.guard_member_person();

commit;
