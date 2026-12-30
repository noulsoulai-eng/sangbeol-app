-- 상벌점 기록을 고친 내역도 남기기 (2026-12-26)
-- 3번에서 만든 cancel_log에 취소·되돌림과 함께 시간 순서로 쌓음.
-- 수정 한 칸: {"a":"edit", "at":시각, "by":계정 번호, "name":"계급 이름", "p":false, "c":[["pts",2,1],["reason","전","후"], …]}
begin;

create or replace function private.keep_created() returns trigger
language plpgsql security definer set search_path to '' as $$
declare c jsonb := '[]';
begin
  if new.cancel_log is distinct from old.cancel_log then
    raise exception '취소·수정 내역은 고칠 수 없어요.';
  end if;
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
  elsif new.canceled_at is distinct from old.canceled_at then
    new.cancel_log := old.cancel_log || jsonb_build_object(
      'a', case when new.canceled_at is null then 'restore' else 'cancel' end,
      'at', now(), 'by', auth.uid(), 'name', coalesce(private.my_name(), ''),
      'p', case when new.canceled_at is null then old.canceled_with_person else new.canceled_with_person end);
  end if;
  if not private.is_admin() and (new.type is distinct from old.type or new.pts is distinct from old.pts or new.person_id is distinct from old.person_id) then
    raise exception '승인된 기록의 점수·구분·사람은 관리자만 고칠 수 있어요.';
  end if;
  new.created_by := old.created_by; new.created_name := old.created_name; new.by_name := old.by_name; new.approved_name := old.approved_name;

  -- 여기부터가 이번에 더한 것: 바뀐 칸만 전후 값을 남김. 바뀐 것이 없으면 남기지 않음.
  if new.person_id is distinct from old.person_id then
    c := c || jsonb_build_array(jsonb_build_array('person',
      (select trim(p.rank || ' ' || p.name) from public.people p where p.id = old.person_id),
      (select trim(p.rank || ' ' || p.name) from public.people p where p.id = new.person_id)));
  end if;
  if new.type is distinct from old.type then c := c || jsonb_build_array(jsonb_build_array('type', old.type, new.type)); end if;
  if new.pts is distinct from old.pts then c := c || jsonb_build_array(jsonb_build_array('pts', old.pts, new.pts)); end if;
  if new.label is distinct from old.label then c := c || jsonb_build_array(jsonb_build_array('label', old.label, new.label)); end if;
  if new.date is distinct from old.date then c := c || jsonb_build_array(jsonb_build_array('date', old.date, new.date)); end if;
  if coalesce(new.category,'') <> coalesce(old.category,'') then c := c || jsonb_build_array(jsonb_build_array('category', coalesce(old.category,''), coalesce(new.category,''))); end if;
  if coalesce(new.reason,'') <> coalesce(old.reason,'') then c := c || jsonb_build_array(jsonb_build_array('reason', coalesce(old.reason,''), coalesce(new.reason,''))); end if;
  if c <> '[]' then
    new.cancel_log := new.cancel_log || jsonb_build_object(
      'a', 'edit', 'at', now(), 'by', auth.uid(), 'name', coalesce(private.my_name(), '서버 관리자'), 'p', false, 'c', c);
  end if;
  return new;
end $$;

-- 고친 적이 있는 기록도 '승인 되돌리기'로 지워지지 않게 함 (3번 파일에서 안내 글만 바꿈)
create or replace function private.keep_canceled() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is not null and old.canceled_at is not null then raise exception '이미 취소된 기록이에요. 먼저 되돌려 주세요.'; end if;
  if auth.uid() is not null and old.cancel_log <> '[]' then raise exception '고치거나 취소한 내역이 남은 기록이라 승인을 되돌릴 수 없어요. 기록을 취소해 주세요.'; end if;
  return old;
end $$;

commit;
