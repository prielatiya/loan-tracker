-- Full schema for a NEW project = all files in supabase/migrations/ in order. Generated; do not edit here.

-- ===== supabase/migrations/20260101000000_init.sql =====
-- הרץ פעם אחת ב-Supabase: SQL Editor -> New query -> הדבק -> Run

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null,
  full_name text not null default '',
  role text not null default 'staff' check (role in ('admin','staff')),
  status text not null default 'pending' check (status in ('pending','active','disabled','rejected','removed')),
  perm_view boolean not null default true,
  perm_message boolean not null default true,
  perm_mark boolean not null default true,
  perm_docs boolean not null default false,
  created_at timestamptz not null default now()
);
create table public.loans (id text primary key, data jsonb not null, created_at timestamptz not null default now());
create table public.templates (id text primary key, data jsonb not null, created_at timestamptz not null default now());
create table public.activity (
  id text primary key,
  at timestamptz not null default now(),
  staff_id uuid not null default auth.uid(),
  data jsonb not null default '{}'
);
create index activity_at on public.activity(at desc);

-- המשתמש הראשון שנרשם הוא המנהל. כל השאר ממתינים לאישור.
create function public.handle_new_user() returns trigger language plpgsql security definer set search_path = public as $$
declare first_user boolean;
begin
  select not exists (select 1 from public.profiles) into first_user;
  insert into public.profiles (id, username, full_name, role, status, perm_view, perm_message, perm_mark, perm_docs)
  values (new.id,
    lower(coalesce(new.raw_user_meta_data->>'username', split_part(new.email, '@', 1))),
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    case when first_user then 'admin' else 'staff' end,
    case when first_user then 'active' else 'pending' end,
    true, true, true, first_user);
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

-- פונקציות עזר להרשאות
create function public.me_ok() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and status = 'active') $$;
create function public.is_admin() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and status = 'active' and role = 'admin') $$;
create function public.has_perm(p text) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and status = 'active' and (role = 'admin' or
    case p when 'view' then perm_view when 'message' then perm_message when 'mark' then perm_mark when 'docs' then perm_docs else false end)) $$;

alter table public.profiles enable row level security;
alter table public.loans enable row level security;
alter table public.templates enable row level security;
alter table public.activity enable row level security;

-- profiles: כל אחד רואה את עצמו, מנהל רואה ומעדכן את כולם
create policy profiles_select on public.profiles for select to authenticated using (id = auth.uid() or public.is_admin());
create policy profiles_update on public.profiles for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- loans
create policy loans_select on public.loans for select to authenticated using (public.has_perm('view'));
create policy loans_insert on public.loans for insert to authenticated with check (public.has_perm('docs'));
create policy loans_delete on public.loans for delete to authenticated using (public.has_perm('docs'));
create policy loans_update on public.loans for update to authenticated using (public.has_perm('mark') or public.has_perm('docs')) with check (public.has_perm('mark') or public.has_perm('docs'));
-- מי שיש לו רק "סימון" יכול לשנות רק סטטוס, החזרה וטופל
create function public.loans_guard() returns trigger language plpgsql as $$
begin
  if public.has_perm('docs') then return new; end if;
  if (new.data - 'status' - 'returnedAt' - 'handled') is distinct from (old.data - 'status' - 'returnedAt' - 'handled') then
    raise exception 'not allowed';
  end if;
  return new;
end $$;
create trigger loans_guard before update on public.loans for each row execute function public.loans_guard();

-- templates: כולם קוראים, רק מנהל כותב
create policy templates_select on public.templates for select to authenticated using (public.me_ok());
create policy templates_write on public.templates for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- activity: כל עובד פעיל מוסיף על שמו, רק מנהל קורא
create policy activity_insert on public.activity for insert to authenticated with check (public.me_ok() and staff_id = auth.uid());
create policy activity_select on public.activity for select to authenticated using (public.is_admin());

-- גישת API: רק למשתמשים מחוברים, ורק לפעולות שיש להן מדיניות. RLS עדיין קובע מה מותר בפועל.
revoke all on public.profiles, public.loans, public.templates, public.activity from anon, authenticated;
grant select, update on public.profiles to authenticated;
grant select, insert, update, delete on public.loans to authenticated;
grant select, insert, update, delete on public.templates to authenticated;
grant select, insert on public.activity to authenticated;

-- ===== supabase/migrations/20261129000000_security_fixes.sql =====
-- Security fixes from the first review (2026-11-29). Safe to run once on an existing project.

-- 1. No more "first user becomes admin": every new signup is pending staff.
--    Username is validated server-side; full name is trimmed and capped.
create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path = public as $$
declare u text;
begin
  u := lower(coalesce(new.raw_user_meta_data->>'username', ''));
  if u !~ '^[a-z0-9._-]{3,30}$' then u := lower(split_part(new.email, '@', 1)); end if;
  insert into public.profiles (id, username, full_name, role, status, perm_view, perm_message, perm_mark, perm_docs)
  values (new.id, u, left(btrim(coalesce(new.raw_user_meta_data->>'full_name', '')), 100),
          'staff', 'pending', true, true, true, false);
  return new;
end $$;

-- 2. Any working permission needs "view" (without it, marking/editing silently fails).
update public.profiles set perm_view = true where (perm_message or perm_mark or perm_docs) and not perm_view;
alter table public.profiles drop constraint if exists perms_need_view;
alter table public.profiles add constraint perms_need_view check (perm_view or not (perm_message or perm_mark or perm_docs));

-- 3. Loans guard: nobody changes a row's id/created_at; "handled.by" is always the caller (admins excepted);
--    mark-only users may change just status (active/returned), returnedAt and handled.
--    Direct database work (SQL editor, owner) is not restricted.
create or replace function public.loans_guard() returns trigger language plpgsql set search_path = public as $$
begin
  if current_user not in ('authenticated', 'anon') then return new; end if;
  if tg_op = 'UPDATE' and (new.id is distinct from old.id or new.created_at is distinct from old.created_at) then
    raise exception 'not allowed';
  end if;
  if jsonb_typeof(new.data->'handled') = 'object'
     and (tg_op = 'INSERT' or (new.data->'handled') is distinct from (old.data->'handled'))
     and (new.data->'handled'->>'by') is distinct from auth.uid()::text
     and not public.is_admin() then
    raise exception 'not allowed';
  end if;
  if tg_op = 'INSERT' or public.has_perm('docs') then return new; end if;
  if (new.data - 'status' - 'returnedAt' - 'handled') is distinct from (old.data - 'status' - 'returnedAt' - 'handled')
     or coalesce(new.data->>'status', 'active') not in ('active', 'returned') then
    raise exception 'not allowed';
  end if;
  return new;
end $$;
drop trigger if exists loans_guard on public.loans;
create trigger loans_guard before insert or update on public.loans for each row execute function public.loans_guard();

-- 4. Activity log: the server sets the time and the author. Clients may only send id and data.
revoke insert on public.activity from authenticated;
grant insert (id, data) on public.activity to authenticated;
alter table public.activity add constraint activity_data_size check (pg_column_size(data) < 4000) not valid;

-- 5. Size limits so a bad import or a bug cannot fill the database.
alter table public.loans add constraint loans_data_size check (pg_column_size(data) < 8000) not valid;
alter table public.templates add constraint templates_data_size check (pg_column_size(data) < 8000) not valid;
alter table public.loans add constraint loans_id_format check (id ~ '^[A-Za-z0-9_-]{1,64}$') not valid;
alter table public.templates add constraint templates_id_format check (id ~ '^[A-Za-z0-9_-]{1,64}$') not valid;
alter table public.activity add constraint activity_id_format check (id ~ '^[A-Za-z0-9_-]{1,64}$') not valid;

-- 6. Helper functions: not callable by anonymous visitors.
revoke execute on function public.me_ok(), public.is_admin(), public.has_perm(text) from public, anon;
grant execute on function public.me_ok(), public.is_admin(), public.has_perm(text) to authenticated;

-- ===== supabase/migrations/20261129010000_service_role_grants.sql =====
-- The admin-users Edge Function runs as service_role. Give it only what it needs.
grant select, update on public.profiles to service_role;
grant insert on public.activity to service_role;

-- ===== supabase/migrations/20261129020000_customer_card.sql =====
-- Customer card: notes and tasks. Users with "mark" (handling) may edit notes/tasks and the handling state,
-- but still not name/phone/dates. Size limit raised so notes and tasks fit.
create or replace function public.loans_guard() returns trigger language plpgsql set search_path = public as $$
begin
  if current_user not in ('authenticated', 'anon') then return new; end if;
  if tg_op = 'UPDATE' and (new.id is distinct from old.id or new.created_at is distinct from old.created_at) then
    raise exception 'not allowed';
  end if;
  if jsonb_typeof(new.data->'handled') = 'object'
     and (tg_op = 'INSERT' or (new.data->'handled') is distinct from (old.data->'handled'))
     and (new.data->'handled'->>'by') is distinct from auth.uid()::text
     and not public.is_admin() then
    raise exception 'not allowed';
  end if;
  if tg_op = 'INSERT' or public.has_perm('docs') then return new; end if;
  if (new.data - 'status' - 'returnedAt' - 'handled' - 'notes' - 'tasks')
       is distinct from (old.data - 'status' - 'returnedAt' - 'handled' - 'notes' - 'tasks')
     or coalesce(new.data->>'status', 'active') not in ('active', 'returned') then
    raise exception 'not allowed';
  end if;
  return new;
end $$;

alter table public.loans drop constraint if exists loans_data_size;
alter table public.loans add constraint loans_data_size check (pg_column_size(data) < 32000) not valid;

-- ===== supabase/migrations/20261129030000_validation_and_audit.sql =====
-- Server-side validation (the database rejects malformed data even if someone bypasses the app)
-- and a tamper-proof audit log written by triggers (clients cannot write or edit it).

-- 1. Shape checks
alter table public.loans drop constraint if exists loans_shape;
alter table public.loans add constraint loans_shape check (
  jsonb_typeof(data) = 'object'
  and char_length(coalesce(data->>'name', '')) between 1 and 200
  and char_length(coalesce(data->>'phone', '')) <= 30
  and char_length(coalesce(data->>'equipment', '')) <= 200
  and char_length(coalesce(data->>'notes', '')) <= 2000
  and coalesce(data->>'status', 'active') in ('active', 'returned')
  and coalesce(data->>'dueDate', '') ~ '^(\d{4}-\d{2}-\d{2})?$'
  and case jsonb_typeof(data->'tasks') when 'array' then jsonb_array_length(data->'tasks') <= 30 when 'null' then true else data->'tasks' is null end
) not valid;
alter table public.loans validate constraint loans_shape;

alter table public.templates drop constraint if exists templates_shape;
alter table public.templates add constraint templates_shape check (
  jsonb_typeof(data) = 'object'
  and char_length(coalesce(data->>'name', '')) <= 100
  and char_length(coalesce(data->>'text', '')) <= 2000
) not valid;
alter table public.templates validate constraint templates_shape;

alter table public.profiles drop constraint if exists profiles_shape;
alter table public.profiles add constraint profiles_shape check (
  username ~ '^[a-z0-9._-]{3,30}$' and char_length(full_name) <= 100
) not valid;
alter table public.profiles validate constraint profiles_shape;

-- 2. Audit log
create table if not exists public.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor uuid default auth.uid(),
  actor_role text not null default current_user,
  tbl text not null,
  op text not null,
  row_id text,
  changed text[],
  detail jsonb
);
create index if not exists audit_log_at on public.audit_log (at desc);
alter table public.audit_log enable row level security;
revoke all on public.audit_log from anon, authenticated;
grant select on public.audit_log to authenticated;
drop policy if exists audit_select on public.audit_log;
create policy audit_select on public.audit_log for select to authenticated using (public.is_admin());

create or replace function public.audit_loans() returns trigger language plpgsql security definer set search_path = public as $$
declare keys text[];
begin
  if tg_op = 'UPDATE' then
    select array_agg(k order by k) into keys from (
      select key k from jsonb_each(new.data) where old.data->key is distinct from value
      union select key from jsonb_each(old.data) where not new.data ? key) x;
    if keys is null and new.id = old.id then return new; end if;
  end if;
  insert into public.audit_log (tbl, op, row_id, changed, detail)
  values ('loans', lower(tg_op), coalesce(new.id, old.id), keys,
          jsonb_build_object('name', coalesce(new.data, old.data)->>'name'));
  return coalesce(new, old);
end $$;
drop trigger if exists audit_loans on public.loans;
create trigger audit_loans after insert or update or delete on public.loans for each row execute function public.audit_loans();

create or replace function public.audit_profiles() returns trigger language plpgsql security definer set search_path = public as $$
declare d jsonb := '{}';
begin
  if new.role is distinct from old.role then d := d || jsonb_build_object('role', jsonb_build_array(old.role, new.role)); end if;
  if new.status is distinct from old.status then d := d || jsonb_build_object('status', jsonb_build_array(old.status, new.status)); end if;
  if (new.perm_view, new.perm_message, new.perm_mark, new.perm_docs) is distinct from (old.perm_view, old.perm_message, old.perm_mark, old.perm_docs) then
    d := d || jsonb_build_object('perms', jsonb_build_array(
      jsonb_build_object('view', old.perm_view, 'message', old.perm_message, 'mark', old.perm_mark, 'docs', old.perm_docs),
      jsonb_build_object('view', new.perm_view, 'message', new.perm_message, 'mark', new.perm_mark, 'docs', new.perm_docs)));
  end if;
  if d = '{}' then return new; end if;
  insert into public.audit_log (tbl, op, row_id, detail) values ('profiles', 'update', new.id::text, d || jsonb_build_object('username', new.username));
  return new;
end $$;
drop trigger if exists audit_profiles on public.profiles;
create trigger audit_profiles after update on public.profiles for each row execute function public.audit_profiles();

create or replace function public.audit_new_user() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (tbl, op, row_id, detail) values ('profiles', 'insert', new.id::text, jsonb_build_object('username', new.username, 'role', new.role, 'status', new.status));
  return new;
end $$;
drop trigger if exists audit_new_user on public.profiles;
create trigger audit_new_user after insert on public.profiles for each row execute function public.audit_new_user();

-- trigger functions are not meant to be called through the API
revoke execute on function public.audit_loans(), public.audit_profiles(), public.audit_new_user() from public, anon, authenticated;

-- 3. Advisor fixes
-- signup trigger function must not be callable over the API
revoke execute on function public.handle_new_user() from public, anon, authenticated;
-- evaluate auth.uid() once per query instead of once per row
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select to authenticated using (id = (select auth.uid()) or (select public.is_admin()));
drop policy if exists activity_insert on public.activity;
create policy activity_insert on public.activity for insert to authenticated with check ((select public.me_ok()) and staff_id = (select auth.uid()));
-- one SELECT policy on templates (the admin write policy no longer also covers SELECT)
drop policy if exists templates_write on public.templates;
create policy templates_insert on public.templates for insert to authenticated with check ((select public.is_admin()));
create policy templates_update on public.templates for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy templates_delete on public.templates for delete to authenticated using ((select public.is_admin()));

-- Supabase Auth (supabase_auth_admin) inserts users; keep its right to run the signup trigger function explicit.
grant execute on function public.handle_new_user() to supabase_auth_admin;

-- ===== supabase/migrations/20261129040000_scan_usage.sql =====
-- Usage log for the scan Edge Function (per-user rate limit / spend cap). Only the function (service_role) uses it.
create table if not exists public.scan_usage (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  at timestamptz not null default now(),
  images int not null default 1
);
create index if not exists scan_usage_user_at on public.scan_usage (user_id, at desc);
alter table public.scan_usage enable row level security;
revoke all on public.scan_usage from anon, authenticated;
grant select, insert on public.scan_usage to service_role;
