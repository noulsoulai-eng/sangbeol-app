-- 2026-12-24 적용함: 당직사령은 한 번에 1명, 당직사령·관리자가 넘기기
create unique index if not exists members_one_duty on public.members ((true)) where is_duty;
-- public.hand_over_duty(target uuid), public.duty_candidates() : Supabase에 적용된 내용과 같음 (security definer, authenticated만 실행)

-- 2026-12-24 적용함 (officer_approve_soldier): 간부·관리자가 병사 가입을 승인하며 명단에 넣기
-- private.is_soldier_signup(members), public.pending_soldiers(), public.approve_soldier(target, unit, plt, person), public.reject_soldier(target)
-- 모두 security definer, authenticated만 실행. 간부는 소속 중대에만 넣거나 연결할 수 있음.
