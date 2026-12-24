// 중대 상벌점: 부여·승인 요청·결과를 폰 알림으로 보냄
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const SUBJECT = "https://noulsoulai-eng.github.io/sangbeol-app/";

let keys: { publicKey: string; privateKey: string } | null = null;
async function readKeys() {
  const { data } = await admin.rpc("push_config_get");
  const row = (data || []).find((r: { k: string }) => r.k === "vapid");
  return row ? JSON.parse(row.v) : null;
}
async function getKeys() {
  if (keys) return keys;
  keys = await readKeys();
  if (!keys) {
    const k = webpush.generateVAPIDKeys();
    await admin.rpc("push_config_set", { key: "vapid", val: JSON.stringify({ publicKey: k.publicKey, privateKey: k.privateKey }) });
    keys = await readKeys();
  }
  return keys!;
}

type Target = { user: string; title: string; body: string; url: string; tag: string };
const kindName = (t: string) => (t === "minus" ? "벌점" : "상점");
const sign = (t: string) => (t === "minus" ? "−" : "+");

async function personLabel(pid: string) {
  const { data: p } = await admin.from("people").select("name,rank").eq("id", pid).maybeSingle();
  return p ? `${p.rank} ${p.name}` : "병사";
}
async function soldierAccount(pid: string, requester: string | null) {
  if (requester) return requester;
  const { data } = await admin.from("members").select("user_id").eq("person_id", pid).eq("role", "soldier").eq("approved", true).eq("blocked", false).limit(1);
  return data && data[0] ? data[0].user_id : null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(jwt);
    const uid = u?.user?.id;
    if (!uid) return json({ error: "로그인이 필요해요" }, 401);
    const body = await req.json().catch(() => ({}));
    const k = await getKeys();
    if (body.kind === "key") return json({ publicKey: k.publicKey });
    webpush.setVapidDetails(SUBJECT, k.publicKey, k.privateKey);

    const targets: Target[] = [];
    const ids = (Array.isArray(body.ids) ? body.ids : body.id ? [body.id] : []).slice(0, 50);
    const reqKinds = ["request", "given", "decided", "give", "givedecided"];
    if (ids.length && reqKinds.includes(body.kind)) {
      const { data: rs } = await admin.from("requests").select("id,person_id,type,label,pts,approver,requester,status,given_by,given_name,give_target,decided_by,decided_name,reject_reason").in("id", ids);
      for (const r of rs || []) {
        const t = r.type || "plus";
        if (body.kind === "request") {
          if (r.status !== "pending" || !r.approver || !(r.requester === uid || r.given_by === uid)) continue;
          targets.push({ user: r.approver, title: `${kindName(t)} 승인 요청`, body: `${await personLabel(r.person_id)} · ${r.label} ${sign(t)}${r.pts}${r.given_name ? ` · 부여 ${r.given_name}` : ""}`, url: "./#req", tag: `req-${r.id}` });
        } else if (body.kind === "give") {
          if (r.status !== "give_pending" || !r.give_target || r.requester !== uid) continue;
          targets.push({ user: r.give_target, title: "부여 요청", body: `${await personLabel(r.person_id)} · ${r.label} +${r.pts}. 받아들이면 부여자가 돼요.`, url: "./#req", tag: `give-${r.id}` });
        } else if (body.kind === "givedecided") {
          const sol = await soldierAccount(r.person_id, r.requester);
          if (r.status === "rejected" && r.decided_by === uid) {
            if (sol) targets.push({ user: sol, title: "부여 요청이 거절됐어요", body: `${r.label} +${r.pts}${r.reject_reason ? ` · ${r.reject_reason}` : ""}. 다시 요청할 수 있어요.`, url: "./#me", tag: `gdec-${r.id}` });
          } else if ((r.status === "draft" || r.status === "pending") && r.given_by === uid) {
            if (sol) targets.push({ user: sol, title: "상점을 부여받았어요", body: `${r.label} +${r.pts} · ${r.given_name}. ${r.status === "pending" ? "승인 간부가 확인 중이에요." : "승인 간부를 골라 요청해 주세요."}`, url: "./#me", tag: `gacc-${r.id}` });
            if (r.status === "pending" && r.approver) targets.push({ user: r.approver, title: "상점 승인 요청", body: `${await personLabel(r.person_id)} · ${r.label} +${r.pts} · 부여 ${r.given_name}`, url: "./#req", tag: `req-${r.id}` });
          }
        } else if (body.kind === "given") {
          if (r.given_by !== uid || r.status !== "draft" || !r.requester) continue;
          targets.push({ user: r.requester, title: "상점을 부여받았어요", body: `${r.label} +${r.pts} · ${r.given_name}. 승인 간부를 골라 요청해 주세요.`, url: "./#me", tag: `given-${r.id}` });
        } else if (body.kind === "decided") {
          if (r.decided_by !== uid || !(r.status === "approved" || r.status === "rejected")) continue;
          const ok = r.status === "approved";
          const msg = `${r.label} ${sign(t)}${r.pts} · ${r.decided_name}${!ok && r.reject_reason ? ` · ${r.reject_reason}` : ""}`;
          const sol = await soldierAccount(r.person_id, r.requester);
          if (sol) targets.push({ user: sol, title: ok ? `${kindName(t)}이 승인됐어요` : `${kindName(t)}이 반려됐어요`, body: msg, url: "./#me", tag: `dec-${r.id}` });
          if (r.given_by && r.given_by !== sol) targets.push({ user: r.given_by, title: ok ? `부여한 ${kindName(t)}이 승인됐어요` : `부여한 ${kindName(t)}이 반려됐어요`, body: `${await personLabel(r.person_id)} · ${msg}`, url: "./#req", tag: `decg-${r.id}` });
        }
      }
    } else if (body.kind === "test") {
      targets.push({ user: uid, title: "중대 상벌점", body: "이 기기에서 알림을 받을 수 있어요.", url: "./", tag: "test" });
    }

    let sent = 0;
    for (const t of targets) {
      const { data: subs } = await admin.from("push_subscriptions").select("id,endpoint,p256dh,auth").eq("user_id", t.user);
      for (const s of subs || []) {
        try {
          await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, JSON.stringify(t), { TTL: 86400 });
          sent++;
        } catch (e) {
          const code = (e as { statusCode?: number }).statusCode;
          if (code === 404 || code === 410) await admin.from("push_subscriptions").delete().eq("id", s.id);
        }
      }
    }
    return json({ sent });
  } catch (e) {
    return json({ error: String((e as Error).message || e) }, 500);
  }
});
