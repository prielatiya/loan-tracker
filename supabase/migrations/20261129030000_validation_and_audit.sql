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
