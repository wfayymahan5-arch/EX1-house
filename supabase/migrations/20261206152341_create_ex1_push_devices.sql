create table if not exists public.ex1_push_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  fcm_token text not null unique,
  platform text not null default 'android' check (platform = 'android'),
  package_name text not null check (package_name in ('com.ex1legend.app.player','com.ex1legend.app.admin')),
  app_version text null,
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  disabled_at timestamptz null
);
create index if not exists ex1_push_devices_user_active_idx
  on public.ex1_push_devices(user_id) where disabled_at is null;
alter table public.ex1_push_devices enable row level security;
revoke all on table public.ex1_push_devices from anon, authenticated;
grant all on table public.ex1_push_devices to service_role;
comment on table public.ex1_push_devices is 'Private device registration records for EX1 Android FCM push notifications. Tokens must never be exposed to client reads.';
