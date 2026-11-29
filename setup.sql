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
