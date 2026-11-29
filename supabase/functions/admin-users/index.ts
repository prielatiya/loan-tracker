// DRAFT, not yet connected to the UI and not tested.
// Lets an admin create an employee with a temporary password, or reset a password, from the app.
// Uses the service-role key, which exists only inside Supabase Edge Functions. Never put it in index.html.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
    const { data: { user } } = await caller.auth.getUser();
    if (!user) return json({ error: "unauthorized" }, 401);
    const { data: isAdmin } = await caller.rpc("is_admin");
    if (!isAdmin) return json({ error: "forbidden" }, 403);

    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const domain = Deno.env.get("EMAIL_DOMAIN") ?? "loans.example.com"; // must equal APP_CONFIG.emailDomain
    const b = await req.json();

    if (b.action === "create") {
      const username = String(b.username ?? "").toLowerCase();
      const password = String(b.password ?? "");
      if (!/^[a-z0-9._-]{3,30}$/.test(username) || password.length < 6) return json({ error: "bad_request" }, 400);
      const { data, error } = await admin.auth.admin.createUser({
        email: `${username}@${domain}`, password, email_confirm: true,
        user_metadata: { username, full_name: String(b.name ?? "") },
      });
      if (error) return json({ error: "create_failed" }, 400);
      const p = b.perms ?? {};
      await admin.from("profiles").update({
        status: "active", perm_view: p.view !== false, perm_message: p.message !== false, perm_mark: p.mark !== false, perm_docs: !!p.docs,
      }).eq("id", data.user.id);
      return json({ id: data.user.id });
    }
    if (b.action === "reset") {
      const password = String(b.password ?? "");
      if (!/^[0-9a-f-]{36}$/.test(String(b.id ?? "")) || password.length < 6) return json({ error: "bad_request" }, 400);
      const { error } = await admin.auth.admin.updateUserById(b.id, { password });
      return error ? json({ error: "reset_failed" }, 400) : json({ ok: true });
    }
    return json({ error: "bad_action" }, 400);
  } catch (_e) {
    return json({ error: "server" }, 500);
  }
});
