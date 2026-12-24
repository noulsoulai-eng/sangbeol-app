-- 2026-12-24 적용함: 당직사령은 한 번에 1명, 당직사령·관리자가 넘기기
create unique index if not exists members_one_duty on public.members ((true)) where is_duty;
-- public.hand_over_duty(target uuid), public.duty_candidates() : Supabase에 적용된 내용과 같음 (security definer, authenticated만 실행)
