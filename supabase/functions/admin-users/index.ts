// supabase/functions/admin-users/index.ts
// Dağıtım:  supabase functions deploy admin-users
// (SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY ortam değişkenleri Supabase tarafından otomatik tanımlanır.)
// Auth kullanıcısı oluşturmak service role gerektirir; bu yüzden istemciden değil buradan yapılır.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // 1) Çağıranı doğrula (JWT)
  const jwt = (req.headers.get("Authorization") || "").replace("Bearer ", "");
  const { data: u } = await admin.auth.getUser(jwt);
  if (!u?.user) return json({ error: "Yetkisiz" }, 401);
  const { data: me } = await admin.from("profiles").select("*").eq("id", u.user.id).maybeSingle();
  if (!me) return json({ error: "Profil bulunamadı" }, 403);
  const isSuper = me.role === "super_admin";
  const isCoAdmin = me.role === "company_admin";
  if (!isSuper && !isCoAdmin) return json({ error: "Bu işlem için yetkiniz yok" }, 403);

  let b: any;
  try { b = await req.json(); } catch { return json({ error: "Geçersiz istek" }, 400); }

  const cleanRole = (r: string) => (r === "super_admin" ? "Kullanıcı" : r || "Kullanıcı");
  const mkUser = async (companyId: string, email: string, password: string, fullName: string, role: string, perms: unknown) => {
    if (!email || !password || password.length < 8) throw new Error("E-posta ve en az 8 karakterli şifre gerekli");
    const { count } = await admin.from("profiles").select("id", { count: "exact", head: true }).eq("company_id", companyId);
    const { data: co } = await admin.from("companies").select("max_users").eq("id", companyId).single();
    if (!co) throw new Error("Şirket bulunamadı");
    if ((count ?? 0) >= co.max_users) throw new Error("Kullanıcı limiti doldu (" + co.max_users + ")");
    const { data: cu, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
    if (error || !cu.user) throw new Error(error?.message || "Kullanıcı oluşturulamadı");
    const { error: pe } = await admin.from("profiles").insert({
      id: cu.user.id, company_id: companyId, email, full_name: fullName || "", role, perms: perms || {},
    });
    if (pe) { await admin.auth.admin.deleteUser(cu.user.id); throw new Error(pe.message); }
    return cu.user.id;
  };
  // Şirket admini yalnızca kendi şirketindeki kullanıcıya dokunabilir
  const target = async (id: string) => {
    const { data: t } = await admin.from("profiles").select("*").eq("id", id).maybeSingle();
    if (!t) throw new Error("Kullanıcı bulunamadı");
    if (!isSuper && t.company_id !== me.company_id) throw new Error("Bu kullanıcıya erişim yok");
    if (t.role === "super_admin" && !isSuper) throw new Error("Bu kullanıcıya erişim yok");
    return t;
  };

  try {
    switch (b.action) {
      case "create_company": {
        if (!isSuper) return json({ error: "Yalnızca süper admin" }, 403);
        if (!b.name || !b.admin_email) return json({ error: "Şirket adı ve admin e-postası gerekli" }, 400);
        const { data: co, error } = await admin.from("companies").insert({
          name: b.name, expires_at: b.expires_at || null, max_users: Number(b.max_users) || 5, is_active: true,
        }).select().single();
        if (error) throw new Error(error.message);
        try {
          await mkUser(co.id, b.admin_email, b.admin_password, b.admin_name, "company_admin", {});
        } catch (e) {
          await admin.from("companies").delete().eq("id", co.id);
          throw e;
        }
        return json({ ok: true, company_id: co.id });
      }
      case "delete_company": {
        if (!isSuper) return json({ error: "Yalnızca süper admin" }, 403);
        const { data: ps } = await admin.from("profiles").select("id").eq("company_id", b.id);
        for (const p of ps || []) await admin.auth.admin.deleteUser(p.id);
        const { error } = await admin.from("companies").delete().eq("id", b.id);
        if (error) throw new Error(error.message);
        return json({ ok: true });
      }
      case "create_user": {
        const cid = isSuper ? b.company_id : me.company_id;
        if (!cid) return json({ error: "company_id gerekli" }, 400);
        const id = await mkUser(cid, b.email, b.password, b.full_name, cleanRole(b.role), b.perms);
        return json({ ok: true, id });
      }
      case "update_user": {
        const t = await target(b.id);
        const upd: Record<string, unknown> = {};
        if (b.full_name !== undefined) upd.full_name = b.full_name;
        if (b.role !== undefined && b.id !== me.id) upd.role = cleanRole(b.role);
        if (b.perms !== undefined) upd.perms = b.perms;
        if (Object.keys(upd).length) {
          const { error } = await admin.from("profiles").update(upd).eq("id", t.id);
          if (error) throw new Error(error.message);
        }
        if (b.password) {
          if (String(b.password).length < 8) throw new Error("Şifre en az 8 karakter olmalı");
          const { error } = await admin.auth.admin.updateUserById(t.id, { password: b.password });
          if (error) throw new Error(error.message);
        }
        return json({ ok: true });
      }
      case "delete_user": {
        const t = await target(b.id);
        if (t.id === me.id) throw new Error("Kendi hesabınızı silemezsiniz");
        const { error } = await admin.auth.admin.deleteUser(t.id);   // profil cascade ile silinir
        if (error) throw new Error(error.message);
        return json({ ok: true });
      }
      default:
        return json({ error: "Bilinmeyen işlem" }, 400);
    }
  } catch (e) {
    return json({ error: (e as Error).message }, 400);
  }
});
