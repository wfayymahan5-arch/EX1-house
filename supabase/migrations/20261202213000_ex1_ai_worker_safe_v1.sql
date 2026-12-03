-- EX1 LEGEND: safe, read-only AI worker queue primitives.
-- This migration only adds queue metadata and tightly scoped service-role RPCs.
-- It does not schedule, deploy, or enable the worker.

alter table private.ai_tasks
  add column if not exists attempt_count integer not null default 0,
  add column if not exists locked_at timestamptz,
  add column if not exists worker_id text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
     where conname = 'ai_tasks_attempt_count_check'
       and conrelid = 'private.ai_tasks'::regclass
  ) then
    alter table private.ai_tasks
      add constraint ai_tasks_attempt_count_check
      check (attempt_count between 0 and 3);
  end if;
end;
$$;

create index if not exists ai_tasks_worker_claim_idx
  on private.ai_tasks (status, priority, created_at)
  where status = 'queued';

create or replace function public.ex1_ai_worker_claim_task(p_worker_id text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_task private.ai_tasks%rowtype;
begin
  if coalesce(current_setting('role', true), '') <> 'service_role'
     or p_worker_id is null or length(p_worker_id) < 3 or length(p_worker_id) > 80 then
    raise exception 'service_role_only' using errcode = '42501';
  end if;

  -- Recover stale claims safely; capped retries prevent infinite loops.
  update private.ai_tasks
     set status = case when attempt_count >= 3 then 'failed' else 'queued' end,
         worker_id = null,
         locked_at = null,
         error_message = case when attempt_count >= 3
           then 'تلاش‌های اجرای خودکار به سقف مجاز رسید.'
           else 'قفل اجرای قبلی منقضی شد؛ وظیفه به صف بازگشت.' end,
         updated_at = now()
   where status = 'running'
     and worker_id is not null
     and (locked_at is null or locked_at < now() - interval '10 minutes');

  -- Do not leave unsupported or sensitive tasks queued forever. Move them to
  -- human review before claiming any task that may be sent to Gemini.
  with deferred as (
    update private.ai_tasks
       set status = 'awaiting_approval',
           final_report = 'این وظیفه خارج از محدوده اجرای خودکار امن است و برای بازبینی انسانی نگه داشته شد.',
           completed_at = now(),
           worker_id = null,
           locked_at = null,
           updated_at = now()
     where status = 'queued'
       and (
         assigned_agent_id is null
         or assigned_agent_id not in ('tester','security','daily','analytics')
         or (title || ' ' || description) ~* '(stars?|ستاره|کیف.?پول|wallet|پاداش|جایزه|prize|reward|payment|credit|debit|پرداخت|واریز|برداشت|ثبت.?نام|registration|signup|مسابقه|tournament|room|روم|نتیجه|result|(^|[^[:alnum:]_])ban([^[:alnum:]_]|$)|moderation|مسدود|حذف کاربر|انتشار|deploy|دیپلوی|تغییر رمز|تغییر دسترسی|account|حساب کاربر)'
       )
     returning id, assigned_agent_id
  )
  insert into private.ai_task_events(task_id, agent_id, event_type, message_fa, details)
  select id, assigned_agent_id, 'approval_requested',
         'وظیفه خارج از محدوده اجرای خودکار امن است و برای بررسی مالک متوقف شد.',
         jsonb_build_object('reason', 'outside_safe_worker_scope')
    from deferred;

  select * into v_task
    from private.ai_tasks
   where status = 'queued'
     and assigned_agent_id in ('tester','security','daily','analytics')
     and attempt_count < 3
     and not (
       (title || ' ' || description) ~* '(stars?|ستاره|کیف.?پول|wallet|پاداش|جایزه|prize|reward|payment|credit|debit|پرداخت|واریز|برداشت|ثبت.?نام|registration|signup|مسابقه|tournament|room|روم|نتیجه|result|(^|[^[:alnum:]_])ban([^[:alnum:]_]|$)|moderation|مسدود|حذف کاربر|انتشار|deploy|دیپلوی|تغییر رمز|تغییر دسترسی|account|حساب کاربر)'
     )
   order by case priority when 'urgent' then 1 when 'high' then 2 else 3 end, created_at
   limit 1
   for update skip locked;

  if not found then return null; end if;

  update private.ai_tasks
     set status = 'running',
         progress = 10,
         attempt_count = attempt_count + 1,
         worker_id = p_worker_id,
         locked_at = now(),
         error_message = null,
         started_at = coalesce(started_at, now()),
         updated_at = now()
   where id = v_task.id
   returning * into v_task;

  insert into private.ai_task_events(task_id, agent_id, event_type, message_fa, details)
  values (v_task.id, v_task.assigned_agent_id, 'agent_started',
          'Worker امن وظیفه را برای تحلیل فقط‌خواندنی تحویل گرفت.',
          jsonb_build_object('worker_id', p_worker_id, 'attempt', v_task.attempt_count));

  return to_jsonb(v_task);
end;
$$;

create or replace function public.ex1_ai_worker_finish_task(
  p_task_id uuid,
  p_worker_id text,
  p_status text,
  p_report text default null,
  p_error text default null,
  p_model_name text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_task private.ai_tasks%rowtype;
begin
  if coalesce(current_setting('role', true), '') <> 'service_role'
     or p_worker_id is null
     or p_status is null
     or p_status not in ('completed','failed','awaiting_approval')
     or (p_status in ('completed','awaiting_approval') and coalesce(length(trim(p_report)), 0) = 0) then
    raise exception 'service_role_only_or_invalid_status' using errcode = '42501';
  end if;

  update private.ai_tasks
     set status = case when p_status = 'failed' and attempt_count < 3 then 'queued' else p_status end,
         progress = case when p_status = 'completed' then 100 else progress end,
         final_report = case when p_status = 'completed' or p_status = 'awaiting_approval' then left(p_report,12000) else final_report end,
         error_message = case when p_status = 'failed' then left(p_error,500) else null end,
         model_name = coalesce(p_model_name, model_name),
         completed_at = case when p_status in ('completed','awaiting_approval') then now() else null end,
         worker_id = null,
         locked_at = null,
         updated_at = now()
   where id = p_task_id
     and status = 'running'
     and worker_id = p_worker_id
   returning * into v_task;

  if not found then return false; end if;

  insert into private.ai_task_events(task_id, agent_id, event_type, message_fa, details)
  values (
    v_task.id, v_task.assigned_agent_id,
    case when p_status = 'failed' and v_task.status = 'queued' then 'note'
         when p_status = 'completed' then 'completed'
         when p_status = 'failed' then 'failed'
         else 'approval_requested' end,
    case p_status
      when 'completed' then 'گزارش تحلیل فقط‌خواندنی آماده شد.'
      when 'failed' then case when v_task.status = 'queued' then 'اجرای وظیفه ناموفق بود؛ برای تلاش مجدد به صف بازگشت.' else 'اجرای وظیفه پس از رسیدن به سقف تلاش‌ها متوقف شد.' end
      else 'وظیفه خارج از محدوده امن است و برای بررسی انسانی متوقف شد.'
    end,
    jsonb_build_object('worker_id', p_worker_id, 'model', p_model_name, 'error', left(coalesce(p_error,''),500))
  );
  return true;
end;
$$;

revoke all on function public.ex1_ai_worker_claim_task(text) from public, anon, authenticated;
revoke all on function public.ex1_ai_worker_finish_task(uuid,text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.ex1_ai_worker_claim_task(text) to service_role;
grant execute on function public.ex1_ai_worker_finish_task(uuid,text,text,text,text,text) to service_role;
