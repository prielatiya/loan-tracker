// Admin-only: create an employee with a temporary password, or reset an employee's password.
// Uses the service-role key, which exists only inside Supabase Edge Functions. Never put it in index.html.
// Secrets: EMAIL_DOMAIN (must equal APP_CONFIG.emailDomain), ALLOWED_ORIGIN (the GitHub Pages origin).
import { createClient } from "jsr:@supabase/supabase-js@2";

const ORIGIN = Deno.env.get("ALLOWED_ORIGIN") ?? "https://prielatiya.github.io";
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const USER_RE = /^[a-z0-9._-]{3,30}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const goodPassword = (p: string) => p.length >= 10 && p.length <= 72 && /[a-zA-Z]/.test(p) && /\d/.test(p);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "bad_method" }, 405);
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
    const { data: { user } } = await caller.auth.getUser();
    if (!user) return json({ error: "unauthorized" }, 401);
    const { data: isAdmin } = await caller.rpc("is_admin");
    if (isAdmin !== true) return json({ error: "forbidden" }, 403);

    const raw = await req.text();
    if (raw.length > 4000) return json({ error: "bad_request" }, 400);
    const b = JSON.parse(raw);
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const domain = Deno.env.get("EMAIL_DOMAIN") ?? "loans.example.com";
    const log = (data: Record<string, unknown>) =>
      admin.from("activity").insert({ id: "x" + crypto.randomUUID().replace(/-/g, "").slice(0, 20), staff_id: user.id, data });

    if (b.action === "create") {
      const username = String(b.username ?? "").trim().toLowerCase();
      const password = String(b.password ?? "");
      const name = String(b.name ?? "").trim().slice(0, 100);
      if (!USER_RE.test(username) || !name) return json({ error: "bad_request" }, 400);
      if (!goodPassword(password)) return json({ error: "weak_password" }, 400);
      const { data, error } = await admin.auth.admin.createUser({
        email: `${username}@${domain}`, password, email_confirm: true,
        user_metadata: { username, full_name: name },
      });
      if (error || !data.user) return json({ error: /already|exists|registered/i.test(error?.message ?? "") ? "taken" : "create_failed" }, 400);
      const p = b.perms ?? {};
      const docs = !!p.docs, mark = !!p.mark, message = !!p.message;
      const { error: e2 } = await admin.from("profiles").update({
        status: "active", perm_view: true, perm_message: message, perm_mark: mark, perm_docs: docs,
      }).eq("id", data.user.id);
      if (e2) return json({ error: "create_failed" }, 500);
      await log({ type: "staff", note: "יצר עובד: " + name });
      return json({ id: data.user.id });
    }

    if (b.action === "reset") {
      const id = String(b.id ?? "");
      const password = String(b.password ?? "");
      if (!UUID_RE.test(id)) return json({ error: "bad_request" }, 400);
      if (!goodPassword(password)) return json({ error: "weak_password" }, 400);
      if (id === user.id) return json({ error: "forbidden" }, 403); // the admin changes their own password elsewhere
      const { data: target } = await admin.from("profiles").select("role, full_name").eq("id", id).maybeSingle();
      if (!target || target.role === "admin") return json({ error: "forbidden" }, 403);
      const { error } = await admin.auth.admin.updateUserById(id, { password });
      if (error) return json({ error: "reset_failed" }, 400);
      await log({ type: "staff", note: "איפס סיסמה: " + (target.full_name || "עובד") });
      return json({ ok: true });
    }
    return json({ error: "bad_action" }, 400);
  } catch (_e) {
    return json({ error: "server" }, 500);
  }
});
