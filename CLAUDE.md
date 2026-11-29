# Loan Tracker: brief for Claude Code

The owner (Hebrew speaker, non-developer) will give you step-by-step instructions. Follow them, explain in simple Hebrew, and ask before anything destructive or anything that costs money. Never print or commit secrets.

**Read `docs/SPEC.md` first**: it has the full spec, screens, decisions and open items from the planning chat.

## What this is
Equipment-loan tracking app. Customers sign for equipment; the app tracks expiry, flags expired and expiring-in-14-days loans, and opens WhatsApp (`wa.me`) with a fixed template message where only the customer name changes.
- `index.html`: the whole front end (vanilla JS, Hebrew RTL, one file). Hosted on GitHub Pages.
- `setup.sql`: Supabase schema, RLS policies, first-user-becomes-admin trigger.
- `supabase/functions/scan/index.ts`: optional Edge Function that sends document photos to the Anthropic API and returns rows.
- `README.md`: setup steps.
- `supabase/migrations/`: same SQL as `setup.sql` (keep them in sync, or make migrations the source of truth).
- `.github/workflows/pages.yml`: deploys `index.html` to GitHub Pages on push to `main`.
- `docs/external-server/`: older notes for moving to a self-hosted server; reference only.
Config is in `APP_CONFIG` at the top of the script (`supabaseUrl`, `supabaseKey` (anon/publishable only), `scanUrl`, `emailDomain`).

## Design facts to keep
- Login is username + password. Username becomes `<username>@<emailDomain>` for Supabase Auth (Confirm email must be OFF).
- First registered user is `admin`/`active`; everyone else is `pending` until an admin approves and sets permissions: `view`, `message`, `mark`, `docs`.
- Data tables store JSON in `data`. `profiles` holds role, status, permissions.
- Permissions must be enforced in the database (RLS + `loans_guard` trigger), never only in the UI.
- WhatsApp: the app only knows it was opened, not that the message was sent.

## Your job (in this order, unless the owner says otherwise)
1. **Set up the repo**: git init, `.gitignore`, move files into a sensible layout, add `supabase/migrations/` from `setup.sql`, GitHub Actions workflow to deploy to Pages. No secrets in git (the anon key is public by design; `service_role` and `ANTHROPIC_API_KEY` must never appear).
2. **Security review**, report findings first, then fix with the owner's approval:
   - RLS: for each of `anon`, pending, disabled, active-staff with each permission combination, and admin, test select/insert/update/delete on `profiles`, `loans`, `templates`, `activity`. Write this as an automated test script (supabase-js with several test users, or pgTAP) and keep it in the repo.
   - Privilege escalation: can a non-admin change their own `role`, `status` or permissions? Can a `mark`-only user change name/phone/due date (the `loans_guard` trigger)? Can anyone forge `staff_id` in `activity`? Can a user write `handled.by` as someone else?
   - Open sign-up: anyone with the URL can create a pending account. Decide with the owner whether to add an invite code, rate limits, or disable sign-ups after staff are added. Check the first-user-admin race.
   - XSS: audit every `innerHTML` interpolation (names, equipment, templates, imported backup data). Confirm `esc()` is used everywhere and phone numbers reach `wa.me` as digits only.
   - Add a Content-Security-Policy meta tag; pin the supabase-js CDN script with a subresource-integrity hash (or vendor it into the repo).
   - Auth settings: minimum password length, leaked-password protection, rate limits, session length. Username-enumeration through sign-up errors.
   - Edge Function: it verifies the JWT and `has_perm('docs')`; also check image count/size limits, restrict CORS to the Pages origin, add per-user rate limiting and a spend cap, and make sure errors leak nothing.
   - Backup import: admin-only, validate shape and sizes before writing.
   - PostgREST row limit (default 1000) vs the 5000 range the app requests.
3. **Fix** what the owner approves; re-run the tests; show a short before/after summary in Hebrew.
4. **Deploy help**: guide the owner through Supabase project, running the migration, setting config, Pages, and registering the admin account FIRST. Verify end to end with a real second account.
5. **Operations**: document backups (export button, Supabase backups/PITR), how to reset a staff password, how to rotate keys.

## Features to add after the security pass (ask the owner first)
- **Admin creates users and resets passwords from the app.** A draft Edge Function exists: `supabase/functions/admin-users/index.ts` (untested). Review it, deploy it, set the `EMAIL_DOMAIN` secret equal to `APP_CONFIG.emailDomain`, and add UI in the staff screens (create employee with temporary password and permissions; reset password). The service-role key must live only inside the Edge Function.
- **Expiry alerts for the owner** (the owner asked for an alert originally). Propose options (web push on the home-screen app, or a daily WhatsApp/email digest through a scheduled Edge Function), explain trade-offs in simple Hebrew, and build only what the owner chooses.
- **Scan Edge Function**: deploy only if the owner provides an Anthropic API key and accepts per-use cost.

## Rules
- Do not weaken RLS to make something work. Fix the cause.
- Do not add dependencies without saying why.
- Keep it one static file unless the owner asks for a build step.
- Keep the UI in Hebrew, accessible, with 44px touch targets.
