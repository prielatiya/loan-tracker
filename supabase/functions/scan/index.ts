// פונקציית סריקה: מקבלת תמונות, שולחת ל-Claude ומחזירה שורות. מפתח ה-API נשמר כסוד בשרת בלבד.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

const P1 = `התמונות הן צילום של מסמך עם רשימת לקוחות ומספרי הטלפון שלהם. חלץ את כל השורות והחזר JSON בלבד, מערך של אובייקטים במבנה {"name":"שם הלקוח המלא","phone":"מספר טלפון, ספרות בלבד","equipment":"הציוד אם מופיע, אחרת null"}. אל תדלג על שורות. אם שדה חסר או לא קריא, החזר null ואל תנחש.`;
const P2 = (today: string) => `התמונות הן צילום של מסמך עם שמות לקוחות ותוקף ההשאלה שלהם. חלץ את כל השורות והחזר JSON בלבד, מערך של אובייקטים במבנה {"name":"שם הלקוח המלא","days":מספר שלם,"equipment":"הציוד אם מופיע, אחרת null"}. days הוא כמה ימים נשארו עד שהתוקף פג (מספר חיובי), או כמה ימים עברו מאז שפג (מספר שלילי), ו-0 אם פג היום. אם המסמך מציג תאריך פקיעה במקום ימים, חשב את ההפרש מתאריך היום ${today}. אל תדלג על שורות. אם לא ברור, החזר null ואל תנחש.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await sb.auth.getUser();
    if (!user) return json({ error: "unauthorized" }, 401);
    const { data: ok } = await sb.rpc("has_perm", { p: "docs" });
    if (!ok) return json({ error: "forbidden" }, 403);

    const { kind, today, images } = await req.json();
    if (!Array.isArray(images) || images.length < 1 || images.length > 3) return json({ error: "bad_request" }, 400);
    const content = [
      ...images.map((data: string) => ({ type: "image", source: { type: "base64", media_type: "image/jpeg", data } })),
      { type: "text", text: kind === 2 ? P1 : P2(String(today)) }, // doc 1 = days, doc 2 = phones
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
    return json({ rows: JSON.parse(m[0]) });
  } catch (_e) {
    return json({ error: "server" }, 500);
  }
});
