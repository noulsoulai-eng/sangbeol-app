-- 가입할 때 소속을 함께 받기 (2026-12-26)
-- 병사가 가입할 때 중대와 소대를 고르고, 간부에게는 자기 중대라고 쓴 신청(과 소속을 안 쓴 신청)만 보임.
begin;

alter table public.members
  add column want_unit uuid references public.units(id) on delete set null,
  add column want_plt text not null default '';

-- 가입 화면의 중대 고르기. 로그인 전에 부르므로 중대 이름만 줌 (인원 수나 명단은 안 줌).
create function public.signup_units() returns table(id uuid, name text)
language sql stable security definer set search_path to '' as $$
  select u.id, u.name from public.units u order by u.created_at
$$;
revoke all on function public.signup_units() from public;
grant execute on function public.signup_units() to anon, authenticated;

-- 가입 때 쓴 소속을 받아 둠 (소속 두 칸 말고는 12-26 서버 함수 그대로). 승인하기 전에는 권한에 아무 영향이 없음.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path to '' as $$
declare first boolean; k text; rk text;
begin
  select not exists(select 1 from public.members) into first;
  k := coalesce(new.raw_user_meta_data->>'kind','');
  if k not in ('soldier','officer') then k := ''; end if;
  rk := left(coalesce(new.raw_user_meta_data->>'rank',''),10);
  insert into public.members(user_id, email, display_name, rank, role, approved, kind, want_unit, want_plt)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'display_name',''), rk,
          case when first then 'admin'
               when k = 'soldier' or (k = '' and rk in ('이병','일병','상병','병장')) then 'soldier'
               else 'officer' end,
          first, case when first then 'officer' else k end,
          (select u.id from public.units u where u.id::text = new.raw_user_meta_data->>'unit'),
          left(coalesce(new.raw_user_meta_data->>'plt',''),20));
  return new;
end $$;

-- 돌려주는 칸이 늘어 지우고 새로 만듦. 관리자는 모두, 간부는 자기 중대와 소속을 안 쓴 신청만.
drop function public.pending_soldiers();
create function public.pending_soldiers()
returns table(user_id uuid, display_name text, rank text, created_at timestamptz, want_unit uuid, want_plt text)
language sql stable security definer set search_path to '' as $$
  select m.user_id, m.display_name, m.rank, m.created_at, m.want_unit, m.want_plt
  from public.members m
  join public.members self on self.user_id = (select auth.uid()) and self.approved and not self.blocked and self.role in ('admin','officer')
  where not m.approved and not m.blocked and private.is_soldier_signup(m)
    and (self.role = 'admin' or m.want_unit is null or m.want_unit = self.unit_id)
  order by m.created_at
$$;
revoke all on function public.pending_soldiers() from public, anon;
grant execute on function public.pending_soldiers() to authenticated;

commit;
