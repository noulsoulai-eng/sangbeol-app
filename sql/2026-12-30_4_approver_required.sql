-- 상점도 승인받을 간부를 꼭 고르게 하기 (2026-12-26)
begin;

-- 부여하기: 벌점만 막던 것을 상점까지 (그 밖은 그대로)
create or replace function public.give_points(persons uuid[], typ text, item uuid, lbl text, points integer, why text default '', d date default current_date, cat text default '', appr uuid default null)
returns setof uuid language plpgsql security definer set search_path to '' as $$
declare me public.members; nm text; pid uuid; rid uuid;
begin
  select * into me from public.members m where m.user_id = auth.uid() and m.approved and not m.blocked and m.role in ('admin','officer');
  if me.user_id is null then raise exception '간부만 상점·벌점을 부여할 수 있어요.'; end if;
  if typ is null or typ not in ('plus','minus') then raise exception '상점인지 벌점인지 골라 주세요.'; end if;
  if points is null or points < 1 or points > 99 then raise exception '점수는 1~99점이에요.'; end if;
  if coalesce(trim(lbl),'') = '' then raise exception '항목을 골라 주세요.'; end if;
  if appr is null then raise exception '승인받을 간부를 골라 주세요.'; end if;
  if not private.is_approver(appr) or appr = auth.uid() then raise exception '나 말고 다른 간부를 승인 간부로 골라 주세요.'; end if;
  nm := trim(coalesce(me.rank,'') || ' ' || coalesce(me.display_name,''));
  foreach pid in array coalesce(persons, '{}') loop
    if not exists (select 1 from public.people p where p.id = pid and p.active) then raise exception '명단에 없는 인원이 있어요.'; end if;
    insert into public.requests(person_id, requester, type, item_id, category, label, pts, reason, date, status, approver, given_by, given_name)
    values (pid,
            case when typ = 'plus' then (select m.user_id from public.members m where m.person_id = pid and m.role = 'soldier' and m.approved and not m.blocked limit 1) else null end,
            typ, item, coalesce(cat,''), trim(lbl), points, left(coalesce(why,''),500), coalesce(d, current_date),
            'pending', appr, auth.uid(), nm)
    returning id into rid;
    return next rid;
  end loop;
end $$;

-- 병사 신청 받아들이기: 병사가 승인 간부를 안 골랐으면 부여하는 간부가 함께 고름.
-- 요청을 받은 간부 본인만 받아들이거나 거절할 수 있음 (예전에는 서버에서 관리자가 대신 할 수 있었음).
-- 인자가 하나 늘어 예전 것을 지우고 새로 만듦 (같은 이름이 둘이면 서버가 어느 쪽인지 못 고름).
drop function public.decide_give(uuid, boolean, text);
create function public.decide_give(req uuid, ok boolean, why text default '', appr uuid default null)
returns void language plpgsql security definer set search_path to '' as $$
declare r public.requests; me public.members; nm text; newappr uuid;
begin
  select * into me from public.members m where m.user_id = auth.uid() and m.approved and not m.blocked and m.role in ('admin','officer');
  if me.user_id is null then raise exception '간부만 부여 요청을 처리할 수 있어요.'; end if;
  select * into r from public.requests where id = req for update;
  if r.id is null then raise exception '부여 요청을 찾지 못했어요.'; end if;
  if r.status <> 'give_pending' then raise exception '이미 처리된 부여 요청이에요.'; end if;
  if r.give_target is distinct from me.user_id then raise exception '나에게 온 부여 요청만 처리할 수 있어요.'; end if;
  nm := trim(coalesce(me.rank,'') || ' ' || coalesce(me.display_name,''));
  if ok then
    newappr := coalesce(appr, r.approver);
    if newappr is null or (appr is null and newappr = me.user_id) then raise exception '승인받을 간부를 골라 주세요.'; end if;
    if not private.is_approver(newappr) or newappr = me.user_id then raise exception '나 말고 다른 간부를 승인 간부로 골라 주세요.'; end if;
    perform set_config('app.accept_give','1',true);
    update public.requests set given_by = me.user_id, given_name = nm, status = 'pending', approver = newappr, decided_at = now() where id = req;
    perform set_config('app.accept_give','',true);
  else
    update public.requests set status='rejected', decided_by=me.user_id, decided_name=nm, decided_at=now(), reject_reason=left(coalesce(why,''),200) where id=req;
  end if;
end $$;
-- 받아들이기 되돌리기: 받아들인 본인만 (예전에는 관리자도 됐음). 그 밖은 그대로.
create or replace function public.undo_give(req uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare r public.requests; me public.members;
begin
  select * into me from public.members m where m.user_id = auth.uid() and m.approved and not m.blocked and m.role in ('admin','officer');
  if me.user_id is null then raise exception '간부만 할 수 있어요.'; end if;
  select * into r from public.requests where id = req for update;
  if r.id is null then raise exception '찾지 못했어요.'; end if;
  if r.given_by is distinct from me.user_id then raise exception '내가 받아들인 것만 되돌릴 수 있어요.'; end if;
  if r.record_id is not null or r.status not in ('draft','pending') then raise exception '이미 승인돼 되돌릴 수 없어요.'; end if;
  if r.decided_at is null or r.decided_at < now() - interval '2 minutes' then raise exception '되돌릴 수 있는 시간이 지났어요.'; end if;
  perform set_config('app.accept_give','1',true);
  update public.requests set given_by = null, given_name = '', status = 'give_pending', decided_at = null where id = req;
  perform set_config('app.accept_give','',true);
end $$;

revoke all on function public.decide_give(uuid, boolean, text, uuid) from public, anon;
grant execute on function public.decide_give(uuid, boolean, text, uuid) to authenticated;

commit;
