-- 바뀐 것만 받기 + 간부 '계정 지우기' 고치기 (2026-12-26)
-- 이것만 먼저 올려도 옛 화면은 그대로 동작해요. 새 화면은 이것이 없으면 예전처럼 전체를 받아요.
begin;

-- 1. 계정을 지워도 지난 기록의 '누가'는 그대로 두기 ---------------------------------
-- 전에는 계정을 지우면 신청·기록의 부여자 칸을 비우려 했고, '부여자는 바꿀 수 없어요' 규칙이 그것을 막아 삭제가 통째로 실패했음.
-- approver, give_target, canceled_by처럼 외래키 없이 번호와 이름을 남김.
alter table public.requests
  drop constraint requests_given_by_fkey,
  drop constraint requests_decided_by_fkey,
  drop constraint requests_requester_fkey;
alter table public.records drop constraint records_created_by_fkey;

-- 이름은 간부를 새로 고를 때만 채움. 전에는 신청이 바뀔 때마다 다시 찾아서, 지운 간부의 이름이 사라지거나 저장이 실패했음.
-- (이름 채우는 두 곳만 바꿨고 나머지 규칙은 12-26 서버 함수 그대로)
create or replace function private.fill_approver_name() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'UPDATE' and old.status = 'pending' and auth.uid() = old.requester then
    if new.status <> 'pending' or new.person_id is distinct from old.person_id or new.item_id is distinct from old.item_id
       or new.label is distinct from old.label or new.pts is distinct from old.pts or new.reason is distinct from old.reason
       or new.date is distinct from old.date or new.category is distinct from old.category then
      raise exception '보낸 요청은 승인 간부만 바꿀 수 있어요.';
    end if;
  end if;
  if tg_op = 'UPDATE' and new.type is distinct from old.type then
    raise exception '상점·벌점 구분은 바꿀 수 없어요.';
  end if;
  if tg_op = 'UPDATE' and (new.given_by is distinct from old.given_by or new.given_name is distinct from old.given_name)
     and coalesce(current_setting('app.accept_give', true),'') <> '1' then
    raise exception '부여자는 바꿀 수 없어요.';
  end if;
  if tg_op = 'UPDATE' and new.given_by is not null and auth.uid() = old.requester and auth.uid() is distinct from new.given_by
     and (new.label is distinct from old.label or new.pts is distinct from old.pts or new.date is distinct from old.date or new.item_id is distinct from old.item_id) then
    raise exception '부여받은 상점의 내용은 바꿀 수 없어요.';
  end if;
  if new.approver is not null and new.approver = new.given_by then
    raise exception '부여한 간부가 아닌 다른 간부에게 승인을 받아야 해요.';
  end if;
  if new.approver is null then new.approver_name := '';
  elsif tg_op = 'UPDATE' and new.approver is not distinct from old.approver then new.approver_name := old.approver_name;
  else new.approver_name := coalesce((select trim(coalesce(m.rank,'') || ' ' || coalesce(m.display_name,'')) from public.members m where m.user_id = new.approver), '');
  end if;
  if new.give_target is null then new.give_target_name := '';
  elsif tg_op = 'UPDATE' and new.give_target is not distinct from old.give_target then new.give_target_name := old.give_target_name;
  else new.give_target_name := coalesce((select trim(coalesce(m.rank,'') || ' ' || coalesce(m.display_name,'')) from public.members m where m.user_id = new.give_target), '');
  end if;
  if tg_op = 'UPDATE' and old.status = 'draft' and new.status = 'pending' then new.created_at := now(); end if;
  return new;
end $$;

-- 2. 이미 준비돼 있던 읽기 함수 (메인 채널의 linked_person_ids.sql 그대로, 실제 서버에는 아직 없음) ------
create or replace function public.linked_person_ids() returns setof uuid
language sql security definer set search_path to '' as $$
  select m.person_id
  from public.members m
  join public.people p on p.id = m.person_id
  where m.person_id is not null
    and exists (
      select 1 from public.members self
      where self.user_id = auth.uid()
        and self.approved and not self.blocked
        and self.role in ('admin','officer')
        and p.unit_id = self.unit_id
    );
$$;
revoke all on function public.linked_person_ids() from public, anon;
grant execute on function public.linked_person_ids() to authenticated;

-- 3. 바뀐 것만 받기 -------------------------------------------------------------
-- 화면이 가진 묶음별 지문(known)을 보내면, 지금 서버에서 '내가 볼 수 있는 것'의 지문과 견줘 다른 묶음만 돌려줌.
-- 기록은 달별, 인원·신청은 번호 첫 글자별로 묶음. 삭제, 취소, 권한 변경, 알림을 놓친 경우가 모두 지문 차이로 드러남.
-- 지문과 내용을 한 번에(같은 순간의 상태로) 읽으므로 둘이 어긋나지 않음.
-- security invoker: 각 표의 읽기 권한 규칙(RLS)이 그대로 적용됨.
create or replace function public.sync(known jsonb default '{}') returns json
language sql stable security invoker set search_path to '' as $$
  with rows(t, b, k, j) as (
    select 'units', '*', u.id::text, to_json(u)::text from public.units u
    union all select 'items', '*', i.id::text, to_json(i)::text from public.items i
    union all select 'members', '*', m.user_id::text, to_json(m)::text from public.members m
    union all select 'people', left(p.id::text, 1), p.id::text, to_json(p)::text from public.people p
    union all select 'records', to_char(r.date, 'YYYY-MM'), r.id::text, to_json(r)::text from public.records r
    -- 아직 안 끝난 신청은 모두, 끝난 신청은 최근 500건
    union all select 'requests', left(q.id::text, 1), q.id::text, to_json(q)::text from public.requests q where q.status in ('give_pending','draft','pending')
    union all select 'requests', left(q.id::text, 1), q.id::text, to_json(q)::text
      from (select * from public.requests where status in ('approved','rejected') order by created_at desc, id limit 500) q
    union all select 'approvers', '*', to_char(a.n, 'FM000000'), to_json(a.v)::text
      from (select row_number() over () n, v from public.approver_list() v) a
    union all select 'joins', '*', to_char(a.n, 'FM000000'), to_json(a.v)::text
      from (select row_number() over () n, v from public.pending_soldiers() v) a
    union all select 'linked', '*', l::text, to_json(l)::text from public.linked_person_ids() l
  ), packed as (
    select t, b, string_agg(j, ',' order by k) s from rows group by t, b
  ), now_ as (
    select t, b, left(md5(s), 16) h, s from packed
  ), had as (
    select a.key t, x.key b, x.value h from jsonb_each(coalesce(known, '{}')) a, jsonb_each_text(a.value) x
  )
  select coalesce(json_agg(json_build_object('t', coalesce(n.t, h.t), 'b', coalesce(n.b, h.b), 'h', n.h, 'rows', ('[' || n.s || ']')::json)), '[]')
  from now_ n full join had h on h.t = n.t and h.b = n.b
  where n.h is distinct from h.h
$$;
revoke all on function public.sync(jsonb) from public, anon;
grant execute on function public.sync(jsonb) to authenticated;

commit;
