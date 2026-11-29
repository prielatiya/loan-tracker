# Full spec and decisions (handoff from the planning chat)

Owner: Hebrew speaker, non-developer, uses phone and computer. Personal/small-team business tool. UI language: Hebrew, RTL.

## Problem
Customers sign for equipment and return it to the warehouse. In WhatsApp each loan has an expiry. The owner has 100+ active loans and wants to see who expired or is about to, message them quickly, and mark the outcome. He also wanted an alert for expiry (not built yet).

## Navigation (bottom bar, up to 4 controls, middle one slightly larger)
1. **Scan documents** (right)
2. **Home** (middle, larger round button)
3. **Handle loans** (left)
4. **Admin** (manager only)
Search by customer name exists in every control.

## Screens
- **Home:** total loans; number expired; number expiring within 14 days. Tapping each opens a bottom sheet listing those customers. A call-to-action goes to Handle. Button "נוסחי הודעות".
- **Scan:** two document types. Doc 1: names and phone numbers. Doc 2: names and days since expiry or days remaining. Then an **approval screen** merging both by name, flagging rows with missing data (amber), letting the owner edit before saving.
- **Handle:** people who are expired or within 14 days. Next to each name a "הודעה" button leads to **choose message type**, then opens WhatsApp (`https://wa.me/<intl number>?text=<encoded>`) with the ready message. Mark per row: returned to warehouse / handled but not yet returned (the handled mark is void if the due date changes).
- **Message templates (settings):** fixed text per type; the only variable is the customer name (`{שם}`). The link is part of the fixed text. Admin only.
- **Admin hub:** staff and permissions, add documents, activity tracking, templates, backup/restore.
- **Staff:** employees register themselves (name, username, password); admin approves and sets permissions: view overdue, send messages, mark handled/returned, add documents. Admin can disable/remove.
- **Activity log:** who opened a message for whom, who marked what, who added documents. Note: it records WhatsApp was *opened*, never that it was *sent* (impossible to know).

## Decisions
- Israeli phone normalisation: 0xx -> 972xx.
- Status: expired = due date before today; soon = within 14 days.
- Built first inside claude.ai as an artifact (login via Claude accounts), then standalone for external hosting with username/password: GitHub Pages (static) + Supabase (auth, Postgres, RLS) + optional Edge Function for scanning (Anthropic API).
- Permissions are enforced in the database (RLS + trigger), not only in the UI.

## Open items
- Expiry alerts for the owner (not built).
- Admin creating users / resetting passwords from the app (draft Edge Function `admin-users`, not wired).
- Real end-to-end testing against Supabase (only tested with a fake client).
- Scan function needs an Anthropic API key (paid per use).
- App-store/native version was discussed and postponed; web app first.

## Reference material in this repo
- `docs/mockup/`: the approved mockup (13 boards, 390x844), colors: bg #ECEFF1, surface #FFF, text #16222A, muted #5A6A75, accent #0E6A72, danger #B3261E, warn #8A5300, ok #1D6B3B; font Heebo.
- `docs/claude-artifact-version/loans.html`: the working version built for claude.ai (uses Claude-only APIs; do not deploy, use for reference of behavior).
- `docs/external-server/`: notes for self-hosting alternative.
