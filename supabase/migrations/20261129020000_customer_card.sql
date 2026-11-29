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
