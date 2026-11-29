# Security report: loan-tracker

Last full review: 2026-11-29. Live site: https://prielatiya.github.io/loan-tracker/ · Supabase project `nsowyroaazliwlrwtkwd`.

## Architecture (why some common items don't apply)
- Static page on GitHub Pages (`index.html` + vendored `supabase-js`). No server of our own, no cookies, no build step.
- Supabase: Auth (username → `<username>@loans.example.com`), Postgres with Row Level Security, Edge Function `admin-users`.
- All permission checks live in the database (RLS + `loans_guard` trigger + constraints), not in the page.

## Checklist

| Item | Status | How |
|---|---|---|
| Authentication | Done | Supabase Auth, username + password. Self sign-up **disabled**; admin creates staff via `admin-users`. First-user-admin rule removed. |
| Password hashing | Built in | Supabase stores bcrypt hashes; the app never sees or stores passwords. |
| Password policy | Done | Min 10 chars, letters + digits (Supabase setting + app). Leaked-password check needs the paid Pro plan (not enabled). |
| Hide API keys | Done | Only the publishable key is in the page (public by design). `service_role` / secret keys exist only as Edge Function secrets. No Anthropic key set. |
| Secrets in git history | Clean | All 16+ commits scanned for Supabase secret/service keys, JWTs, Anthropic/GitHub tokens, private keys, `.env` files: none. GitHub secret scanning + push protection are on. |
| Compromised keys to rotate | None found | See "Rotating keys" below for the procedure. |
| HTTPS | Enforced | GitHub Pages `https_enforced: true` (http → 301 https). Supabase is HTTPS-only. |
| Secure the database | Done | RLS on every table; anon has no table grants; minimal grants per role. Automated test: **360/360** (`tests/rls_test.sql`). |
| Lock down admin routes | Done | Admin screens are UI only; the data behind them is admin-only in RLS. `admin-users` checks `is_admin()` server-side, can't reset another admin or self. |
| Server-side validation | Done | DB constraints on loans/templates/profiles (lengths, date format, status values, max 30 tasks, row size); id formats; username format; guard trigger limits what "mark" users may change; activity author/time set by the server. |
| Parameterized queries | N/A / safe | All access goes through supabase-js → PostgREST (parameterized). No string-built SQL in functions. |
| XSS | Done | Every dynamic value goes through `esc()`; phone → digits only for `wa.me`; strict CSP (`script-src 'self' 'sha256-…'`, no inline handlers, `object-src 'none'`, `base-uri 'none'`). |
| Security headers | Partial (platform limit) | Pages can't set headers. Done via `<meta>`: CSP, `referrer: no-referrer`. Clickjacking: JS frame guard (meta can't do `frame-ancestors`). |
| CORS | Done | `admin-users` and `scan` allow only `https://prielatiya.github.io`. |
| Session cookies / CSRF | N/A | No cookies: supabase-js sends a bearer token from localStorage, so CSRF doesn't apply. The risk for localStorage tokens is XSS, covered by CSP + escaping. |
| Rate limiting | Done | Supabase Auth's built-in limits (sign-in, sign-up, token refresh). Scan function: per-user cap (20/hour, 100/day) via `scan_usage`. `admin-users` is admin-only. |
| Logging & monitoring | Done | New **tamper-proof audit log** (`audit_log`): DB triggers record every customer insert/update/delete (with changed fields) and every role/status/permission change, with the actor. Clients can't write or erase it. Plus the in-app activity log. Failed logins: Supabase dashboard → Logs → Auth. |
| Password reset links expiring | N/A | No email reset links. Admin resets a password in the app; the employee gets the new one in person. |
| File uploads | Done | Scan: images only, max 3, each shrunk in the browser, server rejects > ~2.5 MB per image / 6 MB total and non-base64. Backup import: admin only, ≤ 5 MB, whitelisted fields. |
| Prices / payments | N/A | The app has no payments. |
| Debug mode | N/A | Static page, no debug flags; errors returned to clients are generic codes. |
| Dependencies | Updated | supabase-js 2.45.4 → **2.119.2** (bundled auth-js had GHSA-8r88-6cj9-9fh5, low). Vendored from the npm tarball, integrity-checked, pinned with SRI. No other runtime dependencies. |
| Unused packages / exposed files | Clean | No package.json. The site serves only `index.html` and `vendor/*.js`; `setup.sql`, docs, tests, `.git` return 404. |
| Supabase security advisor | Addressed | Fixed: signup function callable via API, per-row `auth.uid()` re-evaluation, duplicate template policies. Accepted: `has_perm`/`is_admin`/`me_ok` callable by logged-in users (needed by RLS; reveal only the caller's own status). |

## Accepted risks / not done
- **Leaked-password protection**: Supabase Pro only (paid).
- **Magic link / email OTP** is still enabled in Supabase. Low risk (sign-up is off and staff emails are on a non-existent domain), but it can be turned off: Authentication → Sign In / Providers → Email → "Enable magic links and email OTP".
- **Session length / time-boxed sessions**: Supabase Pro only. Disabling or removing an employee cuts access to data immediately (RLS checks status on every request).
- **Supabase CLI access token** (`loan-tracker-mac`) is stored on the owner's Mac and has full account access. Revoke it when not needed: supabase.com → Account → Access Tokens.
- **Audit log growth**: no automatic cleanup yet. To trim: `delete from public.audit_log where at < now() - interval '1 year';` in the SQL editor.

## How to re-test
- Permissions: `supabase db query --remote=nsowyroaazliwlrwtkwd -f tests/rls_test.sql` → expect `failed: 0`.
- Advisor: `supabase db advisors --remote=nsowyroaazliwlrwtkwd`.
- Outside view: anon requests to `/rest/v1/<table>` must return 401; `/auth/v1/signup` must return `signup_disabled`.

## Operations
- **Backup**: in the app, Admin → "הורדת גיבוי" (JSON with customers, templates, activity). Free plan has daily Supabase backups for 7 days but no point-in-time restore.
- **Reset a staff password**: Admin → staff → employee → "איפוס סיסמה".
- **Read the audit log**: SQL editor → `select * from audit_log order by at desc limit 100;`
- **Rotating keys** (if a key is ever exposed):
  1. Publishable key: Supabase → Settings → API Keys → create new publishable key → put it in `APP_CONFIG.supabaseKey` → push → delete the old key.
  2. Secret / service_role key: Settings → API Keys → roll/create new secret key, then redeploy functions (`supabase functions deploy admin-users --use-api`). Never paste it anywhere else.
  3. Anthropic key (when scan is enabled): create a new key in console.anthropic.com, `supabase secrets set ANTHROPIC_API_KEY=…` (typed by the owner), revoke the old one.
  4. CLI token: supabase.com → Account → Access Tokens → revoke.
