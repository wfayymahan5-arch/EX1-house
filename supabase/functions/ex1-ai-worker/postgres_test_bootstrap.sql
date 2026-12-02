-- Free CI-only PostgreSQL fixture for the EX1 AI worker migration.
-- This file runs only inside an ephemeral GitHub Actions Postgres service.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema private;

create table private.ai_agents (
  id text primary key
);
insert into private.ai_agents(id) values
  ('tester'), ('security'), ('daily'), ('analytics'), ('wallet'), ('room');

create table private.ai_tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text not null,
  requested_by uuid not null,
  assigned_agent_id text references private.ai_agents(id) on delete restrict,
  status text not null default 'queued'
    check (status in ('queued','planning','running','awaiting_approval','completed','failed','cancelled')),
  priority text not null default 'normal'
    check (priority in ('normal','high','urgent')),
  progress integer not null default 0 check (progress between 0 and 100),
  plan jsonb not null default '[]'::jsonb,
  final_report text,
  error_message text,
  model_name text,
  input_tokens integer not null default 0,
  output_tokens integer not null default 0,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  completed_at timestamptz,
  updated_at timestamptz not null default now()
);

create table private.ai_task_events (
  id bigint generated always as identity primary key,
  task_id uuid not null references private.ai_tasks(id) on delete cascade,
  agent_id text references private.ai_agents(id) on delete set null,
  event_type text not null
    check (event_type in ('created','planned','agent_started','progress','agent_completed','approval_requested','approved','rejected','completed','failed','note')),
  message_fa text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- Test-only grants so the service role can inspect fixture rows like Supabase's service role.
grant usage on schema private to service_role;
grant select, insert, update on private.ai_agents, private.ai_tasks, private.ai_task_events to service_role;
