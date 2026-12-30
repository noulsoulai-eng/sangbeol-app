-- 취소하고 되돌린 내역을 계속 남기기 (2026-12-26)
begin;

-- 한 기록에 있었던 취소·되돌림을 순서대로 쌓아 둠. 기록과 같은 줄이라 볼 수 있는 사람도 기록과 같음.
-- 한 칸: {"a":"cancel"|"restore", "at":시각, "by":계정 번호, "name":"계급 이름", "p":인원 삭제·되돌리기와 함께였는지}
alter table public.records add column cancel_log jsonb not null default '[]';
-- 1번을 먼저 올려 그 사이에 취소한 기록이 있으면 첫 줄로 옮김
update public.records set cancel_log = jsonb_build_array(jsonb_build_object('a','cancel','at',canceled_at,'by',canceled_by,'name',canceled_name,'p',canceled_with_person))
  where canceled_at is not null;

-- 취소 표시가 바뀔 때마다 서버가 직접 한 줄을 덧붙임. 화면에서는 내역을 쓰거나 고칠 수 없음.
-- (cancel_log에 관한 부분만 더했고 나머지는 1번 파일 그대로)
create or replace function private.keep_created() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if new.cancel_log is distinct from old.cancel_log then
    raise exception '취소 내역은 고칠 수 없어요.';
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
  return new;
end $$;

-- 취소했다가 되돌린 기록도 '승인 되돌리기'로 지워지지 않게 함. 지워지면 내역도 함께 사라지기 때문.
create or replace function private.keep_canceled() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is not null and old.canceled_at is not null then raise exception '이미 취소된 기록이에요. 먼저 되돌려 주세요.'; end if;
  if auth.uid() is not null and old.cancel_log <> '[]' then raise exception '취소 내역이 남은 기록이라 승인을 되돌릴 수 없어요. 기록을 취소해 주세요.'; end if;
  return old;
end $$;

commit;
