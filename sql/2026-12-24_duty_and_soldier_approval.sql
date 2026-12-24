-- 2026-12-24 적용함: 당직사령은 한 번에 1명, 당직사령·관리자가 넘기기
create unique index if not exists members_one_duty on public.members ((true)) where is_duty;
-- public.hand_over_duty(target uuid), public.duty_candidates() : Supabase에 적용된 내용과 같음 (security definer, authenticated만 실행)

-- 2026-12-24 적용함 (officer_approve_soldier): 간부·관리자가 병사 가입을 승인하며 명단에 넣기
-- private.is_soldier_signup(members), public.pending_soldiers(), public.approve_soldier(target, unit, plt, person), public.reject_soldier(target)
-- 모두 security definer, authenticated만 실행. 간부는 소속 중대에만 넣거나 연결할 수 있음.

-- 2026-12-24 적용함 (request_approver): 상점 신청은 병사가 고른 간부가 승인
-- requests.approver, requests.approver_name(트리거가 채움), private.is_approver, public.approver_list()
-- requests_ins: 승인 간부 필수 / requests_read: 신청자·승인 간부·관리자
-- decide_request: 고른 간부나 관리자만, 기록의 by_name = 승인 간부
-- 당직사령 정리: is_duty 모두 false, hand_over_duty·duty_candidates·members_one_duty 삭제, private.is_duty()는 관리자만

-- 2026-12-24 적용함 (request_drafts): 병사가 받은 상점을 '요청 전(draft)'으로 저장
-- status에 'draft' 추가, requests_ins/requests_upd(본인 draft만, pending으로 바꿀 땐 승인 간부 필수)/requests_del(draft·pending 본인)
-- fill_approver_name 트리거를 insert/update 둘 다, draft→pending 때 created_at 새로

-- 2026-12-24 적용함 (cleanup_roles_and_additions): 역할 admin/officer/soldier만, 가입 기본 역할은 종류대로,
-- can_read_target/can_edit_target/is_officer/is_approver/approver_list에서 소대 간부·열람만·당직 조건 제거,
-- 안 쓰는 private 함수 7개 삭제, members.is_duty 삭제(모두 false였음),
-- records.created_name + 트리거(입력한 사람 자동, 부여자 비면 채움, 수정 때 유지),
-- 병사는 기다리는 요청의 승인 간부만 바꿀 수 있음, 명단 전역·전출 시 병사 계정 막기/복귀 시 풀기,
-- push_subscriptions 표, 항목 '솔선수범 용사' → '솔선수범 병사'
-- (push_config): 알림 서버 키 보관, service_role만 읽음

-- 2026-12-24 적용함 (records_lock_giver): 부여자(by_name)는 기록을 넣는 계정의 계급·이름으로 고정, 수정해도 바뀌지 않음

-- 2026-12-24 적용함 (plus_needs_approval, minus_needs_approval): 상점·벌점 모두 간부가 '부여'하면 requests에 승인 전으로 저장,
-- 부여자와 다른 간부가 승인해야 records에 들어감 (records 직접 입력 막음). requests.type/given_by/given_name, records.approved_name.
-- give_points(persons, typ, item, lbl, points, why, d, cat, appr): 벌점은 appr 필수. send_request(ids, appr): 병사(상점) 또는 부여 간부.
-- 승인된 기록의 점수·구분·사람은 관리자만 고칠 수 있음.
