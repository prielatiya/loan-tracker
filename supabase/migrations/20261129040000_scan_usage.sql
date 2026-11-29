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
