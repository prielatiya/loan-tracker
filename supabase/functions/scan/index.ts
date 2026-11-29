// Scan function: receives document photos, sends them to Claude, returns rows. NOT DEPLOYED YET.
// The API key lives only as a server secret (ANTHROPIC_API_KEY). Before deploying, also set a monthly
// spend limit in the Anthropic console. Secrets: ANTHROPIC_API_KEY, ALLOWED_ORIGIN, optional ANTHROPIC_MODEL,
// SCAN_PER_HOUR (default 20), SCAN_PER_DAY (default 100). Needs the scan_usage table (migration *_scan_usage.sql).
import { createClient } from "jsr:@supabase/supabase-js@2";

const ORIGIN = Deno.env.get("ALLOWED_ORIGIN") ?? "https://prielatiya.github.io";
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

const MAX_BODY = 6_000_000;        // ~3 photos after the app shrinks them to 1600px JPEG
const MAX_IMAGE_B64 = 2_500_000;   // per photo
const B64 = /^[A-Za-z0-9+/]+=*$/;

// Doc 1 = names + days to expiry (negative = expired). Doc 2 = names + phones.
const P_PHONES = `התמונות הן צילום של מסמך עם רשימת לקוחות ומספרי הטלפון שלהם. חלץ את כל השורות והחזר JSON בלבד, מערך של אובייקטים במבנה {"name":"שם הלקוח המלא","phone":"מספר טלפון, ספרות בלבד","equipment":"הציוד אם מופיע, אחרת null"}. אל תדלג על שורות. אם שדה חסר או לא קריא, החזר null ואל תנחש.`;
const P_DAYS = (today: string) => `התמונות הן צילום של מסמך עם שמות לקוחות ותוקף ההשאלה שלהם. חלץ את כל השורות והחזר JSON בלבד, מערך של אובייקטים במבנה {"name":"שם הלקוח המלא","days":מספר שלם,"equipment":"הציוד אם מופיע, אחרת null"}. days הוא כמה ימים נשארו עד שהתוקף פג (מספר חיובי), או כמה ימים עברו מאז שפג (מספר שלילי), ו-0 אם פג היום. אם המסמך מציג תאריך פקיעה במקום ימים, חשב את ההפרש מתאריך היום ${today}. אל תדלג על שורות. אם לא ברור, החזר null ואל תנחש.`;

const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "bad_method" }, 405);
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const sb = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await sb.auth.getUser();
    if (!user) return json({ error: "unauthorized" }, 401);
    const { data: ok } = await sb.rpc("has_perm", { p: "docs" });
    if (ok !== true) return json({ error: "forbidden" }, 403);

    // per-user rate limit (also caps spend)
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const perHour = Number(Deno.env.get("SCAN_PER_HOUR") ?? 20), perDay = Number(Deno.env.get("SCAN_PER_DAY") ?? 100);
    const since = (ms: number) => new Date(Date.now() - ms).toISOString();
    const count = async (ms: number) =>
      (await admin.from("scan_usage").select("id", { count: "exact", head: true }).eq("user_id", user.id).gte("at", since(ms))).count ?? 0;
    if ((await count(3600e3)) >= perHour || (await count(86400e3)) >= perDay) return json({ error: "rate_limited" }, 429);

    const raw = await req.text();
    if (raw.length > MAX_BODY) return json({ error: "too_large" }, 413);
    const { kind, today, images } = JSON.parse(raw);
    if (kind !== 1 && kind !== 2) return json({ error: "bad_request" }, 400);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(String(today))) return json({ error: "bad_request" }, 400);
    if (!Array.isArray(images) || images.length < 1 || images.length > 3) return json({ error: "bad_request" }, 400);
    for (const im of images) {
      if (typeof im !== "string" || im.length > MAX_IMAGE_B64 || !B64.test(im)) return json({ error: "bad_image" }, 400);
    }
    await admin.from("scan_usage").insert({ user_id: user.id, images: images.length });

    const content = [
      ...images.map((data: string) => ({ type: "image", source: { type: "base64", media_type: "image/jpeg", data } })),
      { type: "text", text: kind === 2 ? P_PHONES : P_DAYS(String(today)) },
    ];
    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": Deno.env.get("ANTHROPIC_API_KEY")!, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({ model: Deno.env.get("ANTHROPIC_MODEL") ?? "claude-sonnet-5-5", max_tokens: 4000, messages: [{ role: "user", content }] }),
    });
    if (!r.ok) return json({ error: "upstream" }, r.status === 429 ? 429 : 502);
    const out = await r.json();
    const text: string = out.content?.map((c: { text?: string }) => c.text ?? "").join("") ?? "";
    const m = text.match(/\[[\s\S]*\]/);
    if (!m) return json({ error: "no_json" }, 502);
    const parsed = JSON.parse(m[0]);
    if (!Array.isArray(parsed)) return json({ error: "no_json" }, 502);
    // keep only known fields, with types and sizes checked
    const rows = parsed.slice(0, 500).map((x: Record<string, unknown>) => ({
      name: str(x?.name, 200),
      phone: str(x?.phone, 30).replace(/[^\d+]/g, ""),
      equipment: str(x?.equipment, 200) || null,
      days: Number.isInteger(x?.days) && Math.abs(x.days as number) < 10000 ? x.days : null,
    })).filter((x: { name: string }) => x.name);
    return json({ rows });
  } catch (_e) {
    return json({ error: "server" }, 500);
  }
});
