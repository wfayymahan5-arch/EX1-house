
-- Applied to EX1 LEGEND production as migration 20261204115010.
create table if not exists private.ai_missions (
  id uuid primary key default gen_random_uuid(),
  mission_type text not null check (mission_type in ('wallet_daily_audit')),
  title text not null check (char_length(btrim(title)) between 3 and 140),
  description text not null default '',
  assigned_agent_ids text[] not null default array['wallet']::text[],
  schedule_kind text not null default 'daily' check (schedule_kind = 'daily'),
  schedule_timezone text not null default 'Asia/Tehran',
  run_at_local time not null default time '09:00',
  next_run_at timestamptz not null,
  last_run_at timestamptz,
  enabled boolean not null default false,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists ai_missions_due_idx on private.ai_missions(next_run_at) where enabled = true;

create table if not exists private.ai_mission_runs (
  id uuid primary key default gen_random_uuid(),
  mission_id uuid not null references private.ai_missions(id) on delete cascade,
  task_id uuid references private.ai_tasks(id) on delete set null,
  scheduled_for timestamptz not null,
  status text not null default 'running' check (status in ('running','completed','failed')),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  findings_count integer not null default 0,
  summary_fa text,
  error_message text,
  created_at timestamptz not null default now(),
  unique (mission_id, scheduled_for)
);
create index if not exists ai_mission_runs_mission_idx on private.ai_mission_runs(mission_id, started_at desc);

create table if not exists private.ai_wallet_audit_findings (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references private.ai_mission_runs(id) on delete cascade,
  ledger_id uuid not null references private.wallet_ledger(id) on delete restrict,
  account_id uuid not null references private.wallet_accounts(id) on delete restrict,
  user_id uuid references public.profiles(id) on delete set null,
  rule_code text not null,
  severity text not null check (severity in ('low','medium','high')),
  reason_fa text not null,
  evidence jsonb not null default '{}'::jsonb,
  detected_at timestamptz not null default now(),
  unique (run_id, ledger_id, rule_code)
);
create index if not exists ai_wallet_findings_user_idx on private.ai_wallet_audit_findings(user_id, detected_at desc);

alter table private.ai_missions enable row level security;
alter table private.ai_mission_runs enable row level security;
alter table private.ai_wallet_audit_findings enable row level security;
revoke all on private.ai_missions from public, anon, authenticated;
revoke all on private.ai_mission_runs from public, anon, authenticated;
revoke all on private.ai_wallet_audit_findings from public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.ai_mission_scheduler_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_mission private.ai_missions%rowtype;
  v_owner_id uuid;
  v_scheduled_for timestamptz;
  v_run_id uuid;
  v_task_id uuid;
  v_findings integer;
  v_report text;
  v_next_local timestamp;
  v_processed integer := 0;
begin
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('ex1-ai-mission-scheduler')) then
    return jsonb_build_object('ok', true, 'skipped', true, 'reason', 'scheduler_already_running');
  end if;

  select so.user_id into v_owner_id
  from private.system_owner so
  where so.singleton is true
  limit 1;

  if v_owner_id is null then
    raise exception 'system_owner_not_configured';
  end if;

  for v_mission in
    select *
    from private.ai_missions
    where enabled = true and next_run_at <= now()
    order by next_run_at
    for update skip locked
    limit 5
  loop
    v_scheduled_for := v_mission.next_run_at;
    insert into private.ai_mission_runs(mission_id, scheduled_for, status)
    values (v_mission.id, v_scheduled_for, 'running')
    on conflict (mission_id, scheduled_for) do nothing
    returning id into v_run_id;

    if v_run_id is null then
      v_next_local := (now() at time zone v_mission.schedule_timezone)::date + v_mission.run_at_local;
      if (v_next_local at time zone v_mission.schedule_timezone) <= now() then
        v_next_local := v_next_local + interval '1 day';
      end if;
      update private.ai_missions
      set next_run_at = v_next_local at time zone v_mission.schedule_timezone,
          updated_at = now()
      where id = v_mission.id;
      continue;
    end if;

    begin
      with ledger_ordered as (
        select
          l.id, l.account_id, a.user_id, l.entry_type, l.amount_units,
          l.balance_after_units, l.reason, l.created_at,
          lag(l.balance_after_units) over (
            partition by l.account_id order by l.created_at, l.id
          ) as previous_balance
        from private.wallet_ledger l
        join private.wallet_accounts a on a.id = l.account_id
      ),
      findings as (
        select
          id as ledger_id, account_id, user_id,
          'balance_chain_mismatch'::text as rule_code,
          'high'::text as severity,
          'مانده ثبت‌شده با تراکنش قبلی و مبلغ این تراکنش سازگار نیست.'::text as reason_fa,
          jsonb_build_object(
            'previous_balance_units', previous_balance,
            'entry_type', entry_type,
            'amount_units', amount_units,
            'recorded_balance_units', balance_after_units
          ) as evidence
        from ledger_ordered
        where previous_balance is not null
          and balance_after_units <>
            previous_balance + case when entry_type = 'credit' then amount_units else -amount_units end

        union all

        select l.id, l.account_id, a.user_id,
          'transaction_burst', 'medium',
          'تعداد تراکنش‌های این کیف پول در بازه ۱۰ دقیقه‌ای غیرعادی است.',
          jsonb_build_object('transactions_in_10m', burst.n, 'window_minutes', 10)
        from private.wallet_ledger l
        join private.wallet_accounts a on a.id = l.account_id
        join lateral (
          select count(*)::integer as n
          from private.wallet_ledger x
          where x.account_id = l.account_id
            and x.created_at between l.created_at - interval '10 minutes' and l.created_at
        ) burst on true
        where burst.n >= 9

        union all

        select l.id, l.account_id, a.user_id,
          'repeated_amount_pattern', 'medium',
          'چند تراکنش هم‌نوع با مبلغ یکسان در فاصله کوتاه ثبت شده‌اند.',
          jsonb_build_object('matching_transactions_in_5m', repeated.n, 'amount_units', l.amount_units, 'entry_type', l.entry_type)
        from private.wallet_ledger l
        join private.wallet_accounts a on a.id = l.account_id
        join lateral (
          select count(*)::integer as n
          from private.wallet_ledger x
          where x.account_id = l.account_id
            and x.entry_type = l.entry_type
            and x.amount_units = l.amount_units
            and x.created_at between l.created_at - interval '5 minutes' and l.created_at
        ) repeated on true
        where repeated.n >= 3

        union all

        select l.id, l.account_id, a.user_id,
          'future_timestamp', 'high',
          'زمان ثبت تراکنش بیش از پنج دقیقه در آینده قرار دارد.',
          jsonb_build_object('transaction_created_at', l.created_at, 'database_now', now())
        from private.wallet_ledger l
        join private.wallet_accounts a on a.id = l.account_id
        where l.created_at > now() + interval '5 minutes'
      )
      insert into private.ai_wallet_audit_findings(
        run_id, ledger_id, account_id, user_id, rule_code, severity, reason_fa, evidence
      )
      select v_run_id, f.ledger_id, f.account_id, f.user_id,
             f.rule_code, f.severity, f.reason_fa, f.evidence
      from findings f
      on conflict (run_id, ledger_id, rule_code) do nothing;

      select count(*) into v_findings
      from private.ai_wallet_audit_findings
      where run_id = v_run_id;

      select case
        when v_findings = 0 then
          'بررسی روزانه کیف پول‌ها انجام شد. مورد مشکوکی بر اساس قواعد فعلی پیدا نشد.'
        else
          'بررسی روزانه کیف پول‌ها انجام شد. ' || v_findings::text ||
          ' مورد نیازمند بررسی مالک شناسایی شد. شناسه کاربر و تراکنش در جزئیات گزارش ثبت شده است.'
      end
      into v_report;

      select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', f.user_id,
        'transaction_id', f.ledger_id,
        'account_id', f.account_id,
        'rule', f.rule_code,
        'severity', f.severity,
        'reason', f.reason_fa,
        'evidence', f.evidence
      ) order by case f.severity when 'high' then 1 when 'medium' then 2 else 3 end), '[]'::jsonb)::text
      into v_report
      from private.ai_wallet_audit_findings f
      where f.run_id = v_run_id;

      v_report := case
        when v_findings = 0 then
          'خلاصه: بررسی روزانه انجام شد و مورد مشکوکی با قواعد فعلی پیدا نشد.' ||
          E'\nروش: کنترل زنجیره مانده، تراکنش‌های پرتعداد، الگوی مبلغ تکراری و زمان‌های غیرعادی.' ||
          E'\nاین بررسی فقط‌خواندنی است و هیچ موجودی یا تراکنشی تغییر نکرد.'
        else
          'خلاصه: ' || v_findings::text || ' یافته برای بررسی مالک ثبت شد.' ||
          E'\nجزئیات یافته‌ها (شناسه کاربر و تراکنش): ' || left(v_report, 9000) ||
          E'\nاین موارد هشدار تحلیلی‌اند، نه اثبات تقلب. هیچ موجودی یا تراکنشی تغییر نکرد.'
      end;

      insert into private.ai_tasks(
        title, description, requested_by, assigned_agent_id, status, priority,
        progress, plan, final_report, model_name, started_at, completed_at
      ) values (
        left(v_mission.title || ' · ' || to_char(now(), 'YYYY-MM-DD HH24:MI'), 140),
        v_mission.description,
        v_owner_id,
        'wallet',
        'completed',
        case when v_findings > 0 then 'high' else 'normal' end,
        100,
        jsonb_build_array(jsonb_build_object(
          'kind', 'scheduled_read_only_wallet_audit',
          'mission_id', v_mission.id,
          'run_id', v_run_id,
          'rules', jsonb_build_array('balance_chain_mismatch','transaction_burst','repeated_amount_pattern','future_timestamp')
        )),
        v_report,
        'ex1-wallet-audit-sql-v1',
        now(),
        now()
      ) returning id into v_task_id;

      update private.ai_mission_runs
      set task_id = v_task_id,
          status = 'completed',
          finished_at = now(),
          findings_count = v_findings,
          summary_fa = case when v_findings = 0 then
            'بررسی کامل شد؛ یافته مشکوکی ثبت نشد.'
            else v_findings::text || ' یافته برای بازبینی مالک ثبت شد.' end
      where id = v_run_id;

      insert into private.ai_task_events(task_id, agent_id, event_type, message_fa, details)
      values (
        v_task_id, 'wallet', 'completed',
        case when v_findings = 0 then 'ممیزی زمان‌بندی‌شده کیف پول کامل شد؛ مورد مشکوکی یافت نشد.'
             else 'ممیزی زمان‌بندی‌شده کیف پول کامل شد؛ یافته‌ها برای بازبینی مالک ثبت شدند.' end,
        jsonb_build_object('mission_id', v_mission.id, 'run_id', v_run_id, 'findings_count', v_findings, 'read_only', true)
      );

      v_processed := v_processed + 1;
    exception when others then
      update private.ai_mission_runs
      set status = 'failed', finished_at = now(), error_message = left(sqlerrm, 500)
      where id = v_run_id;
    end;

    v_next_local := (now() at time zone v_mission.schedule_timezone)::date + v_mission.run_at_local;
    if (v_next_local at time zone v_mission.schedule_timezone) <= now() then
      v_next_local := v_next_local + interval '1 day';
    end if;
    update private.ai_missions
    set last_run_at = now(),
        next_run_at = v_next_local at time zone v_mission.schedule_timezone,
        updated_at = now()
    where id = v_mission.id;

    v_run_id := null;
  end loop;

  return jsonb_build_object('ok', true, 'processed', v_processed);
end;
$function$



revoke all on function private.ai_mission_scheduler_tick() from public, anon, authenticated;

insert into private.ai_missions(
  mission_type, title, description, assigned_agent_ids, schedule_kind,
  schedule_timezone, run_at_local, next_run_at, enabled, created_by
)
select
  'wallet_daily_audit',
  'ممیزی روزانه کیف پول‌ها',
  'هر روز دفترکل کیف پول‌ها را فقط‌خواندنی بررسی کن؛ الگوهای غیرعادی را همراه شناسه کاربر و تراکنش برای بازبینی مالک گزارش بده. هیچ موجودی یا تراکنشی تغییر نکند.',
  array['wallet']::text[],
  'daily',
  'Asia/Tehran',
  time '09:00',
  now(),
  true,
  so.user_id
from private.system_owner so
where so.singleton is true
  and not exists (select 1 from private.ai_missions m where m.mission_type = 'wallet_daily_audit');

do $do$
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'ex1-ai-mission-scheduler';
  perform cron.schedule('ex1-ai-mission-scheduler', '* * * * *', 'select private.ai_mission_scheduler_tick();');
end
$do$;
