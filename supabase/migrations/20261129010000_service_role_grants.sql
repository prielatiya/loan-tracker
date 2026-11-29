-- The admin-users Edge Function runs as service_role. Give it only what it needs.
grant select, update on public.profiles to service_role;
grant insert on public.activity to service_role;
