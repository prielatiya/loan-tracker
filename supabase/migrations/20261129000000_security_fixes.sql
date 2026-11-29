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
