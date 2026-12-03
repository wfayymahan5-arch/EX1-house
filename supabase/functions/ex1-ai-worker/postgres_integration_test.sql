-- End-to-end behavior checks against an ephemeral PostgreSQL 17 CI database.
-- Verify that application roles cannot execute the worker RPCs directly.
do $$
begin
  if has_function_privilege('anon', 'public.ex1_ai_worker_claim_task(text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.ex1_ai_worker_claim_task(text)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.ex1_ai_worker_claim_task(text)', 'EXECUTE')
     or has_function_privilege('anon', 'public.ex1_ai_worker_finish_task(uuid,text,text,text,text,text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.ex1_ai_worker_finish_task(uuid,text,text,text,text,text)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.ex1_ai_worker_finish_task(uuid,text,text,text,text,text)', 'EXECUTE') then
    raise exception 'function_execute_grants_are_not_restricted';
  end if;
end;
$$;

-- Temporarily grant the function to anon only inside this disposable test DB,
-- proving its in-function role guard also rejects callers outside service_role.
grant execute on function public.ex1_ai_worker_claim_task(text) to anon;
set role anon;
do $$
begin
  begin
    perform public.ex1_ai_worker_claim_task('ci-worker');
    raise exception 'non_service_role_claim_was_not_rejected';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;
revoke execute on function public.ex1_ai_worker_claim_task(text) from anon;

-- Simulate the role PostgREST sets after validating the service-role JWT.
set role service_role;
do $$
declare
  v_task jsonb;
  v_task_id uuid;
  v_safe_id uuid;
  v_blocked_id uuid;
  v_guard_id uuid;
  v_retry_id uuid;
  v_stale_id uuid;
  v_legacy_id uuid;
  v_max_retry_id uuid;
  v_status text;
  v_report text;
  v_attempt integer;
  v_ok boolean;
  i integer;
begin
  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id)
  values ('Routine UI diagnostics', 'Read-only diagnostics for UI errors.', '00000000-0000-0000-0000-000000000001', 'tester')
  returning id into v_safe_id;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id)
  values ('Wallet balance review', 'Inspect wallet balance.', '00000000-0000-0000-0000-000000000001', 'analytics')
  returning id into v_blocked_id;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id)
  values ('Tournament room review', 'Inspect tournament room results.', '00000000-0000-0000-0000-000000000001', 'analytics');

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id)
  values ('Registration rewards', 'Review registration reward payments.', '00000000-0000-0000-0000-000000000001', 'tester')
  returning id into v_guard_id;

  select status into v_status from private.ai_tasks where title = 'Tournament room review';
  if v_status <> 'awaiting_approval' then raise exception 'unsupported_agent_task_was_not_deferred'; end if;

  select status into v_status from private.ai_tasks where id = v_guard_id;
  if v_status <> 'awaiting_approval' then raise exception 'sensitive_text_task_was_not_deferred'; end if;

  v_task := public.ex1_ai_worker_claim_task('ci-worker');
  if v_task is null or (v_task->>'id')::uuid <> v_safe_id then
    raise exception 'safe_task_not_claimed_or_sensitive_task_was_claimed';
  end if;

  select status, attempt_count into v_status, v_attempt
    from private.ai_tasks where id = v_safe_id;
  if v_status <> 'running' or v_attempt <> 1 then
    raise exception 'claim_did_not_set_running_and_attempt_count';
  end if;

  select status into v_status from private.ai_tasks where id = v_blocked_id;
  if v_status <> 'awaiting_approval' then
    raise exception 'sensitive_task_was_not_routed_to_human_review';
  end if;
  if not exists (
    select 1 from private.ai_task_events
     where task_id = v_blocked_id and event_type = 'approval_requested'
  ) then raise exception 'sensitive_task_review_event_was_not_written'; end if;

  v_ok := public.ex1_ai_worker_finish_task(v_safe_id, 'wrong-worker', 'completed', 'غلط');
  if v_ok then raise exception 'wrong_worker_finished_task'; end if;

  v_ok := public.ex1_ai_worker_finish_task(v_safe_id, 'ci-worker', 'completed', 'گزارش آزمایشی تکمیل شد.', null, 'ci-test-model');
  if not v_ok then raise exception 'right_worker_could_not_finish_task'; end if;

  select status, progress, final_report into v_status, v_attempt, v_report
    from private.ai_tasks where id = v_safe_id;
  if v_status <> 'completed' or v_attempt <> 100 or v_report <> 'گزارش آزمایشی تکمیل شد.' then
    raise exception 'completed_task_state_is_invalid';
  end if;
  if not exists (
    select 1 from private.ai_task_events
     where task_id = v_safe_id and event_type = 'completed'
  ) then raise exception 'completed_event_was_not_written'; end if;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id)
  values ('Report required', 'Must have a report.', '00000000-0000-0000-0000-000000000001', 'tester')
  returning id into v_guard_id;
  v_task := public.ex1_ai_worker_claim_task('ci-worker');
  if (v_task->>'id')::uuid <> v_guard_id then raise exception 'report_guard_task_not_claimed'; end if;

  begin
    perform public.ex1_ai_worker_finish_task(v_guard_id, 'ci-worker', 'completed', null);
    raise exception 'empty_completion_report_was_not_rejected';
  exception when insufficient_privilege then
    null;
  end;

  v_ok := public.ex1_ai_worker_finish_task(v_guard_id, 'ci-worker', 'awaiting_approval', 'برای بررسی انسانی نگه داشته شد.');
  if not v_ok then raise exception 'approval_hold_with_report_failed'; end if;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id)
  values ('Retry behavior', 'Safe diagnostic retry test.', '00000000-0000-0000-0000-000000000001', 'tester')
  returning id into v_retry_id;

  for i in 1..3 loop
    v_task := public.ex1_ai_worker_claim_task('retry-worker');
    if v_task is null or (v_task->>'id')::uuid <> v_retry_id then
      raise exception 'retry_claim_failed_on_attempt_%', i;
    end if;
    v_ok := public.ex1_ai_worker_finish_task(v_retry_id, 'retry-worker', 'failed', null, 'ci simulated failure');
    if not v_ok then raise exception 'retry_finish_failed_on_attempt_%', i; end if;
    select status, attempt_count into v_status, v_attempt
      from private.ai_tasks where id = v_retry_id;
    if i < 3 and v_status <> 'queued' then
      raise exception 'failed_task_was_not_requeued_before_limit';
    elsif i = 3 and v_status <> 'failed' then
      raise exception 'retry_limit_did_not_stop_task';
    end if;
  end loop;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id, status, attempt_count, worker_id, locked_at, started_at)
  values ('Recover stale worker lock', 'Read-only stale lock recovery test.', '00000000-0000-0000-0000-000000000001', 'tester', 'running', 1, 'old-worker', now() - interval '20 minutes', now() - interval '20 minutes')
  returning id into v_stale_id;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id, status, started_at)
  values ('Legacy task must not be reset', 'Legacy running row without worker lock.', '00000000-0000-0000-0000-000000000001', 'tester', 'running', now() - interval '20 minutes')
  returning id into v_legacy_id;

  v_task := public.ex1_ai_worker_claim_task('new-worker');
  if v_task is null or (v_task->>'id')::uuid <> v_stale_id then
    raise exception 'stale_worker_lock_was_not_recovered';
  end if;

  select attempt_count into v_attempt from private.ai_tasks where id = v_stale_id;
  if v_attempt <> 2 then raise exception 'stale_task_attempt_was_not_incremented'; end if;

  select status into v_status from private.ai_tasks where id = v_legacy_id;
  if v_status <> 'running' then raise exception 'legacy_running_task_was_modified'; end if;

  v_ok := public.ex1_ai_worker_finish_task(v_stale_id, 'new-worker', 'completed', 'قفل منقضی بازیابی شد.');
  if not v_ok then raise exception 'recovered_stale_task_could_not_finish'; end if;

  insert into private.ai_tasks(title, description, requested_by, assigned_agent_id, status, attempt_count, worker_id, locked_at)
  values ('Exhausted stale task', 'Must stop after max retries.', '00000000-0000-0000-0000-000000000001', 'tester', 'running', 3, 'abandoned-worker', now() - interval '20 minutes')
  returning id into v_max_retry_id;

  v_task := public.ex1_ai_worker_claim_task('final-worker');
  if v_task is not null then raise exception 'unexpected_task_claimed_after_queue_was_empty'; end if;

  select status into v_status from private.ai_tasks where id = v_max_retry_id;
  if v_status <> 'failed' then raise exception 'exhausted_stale_task_was_not_failed'; end if;

  select status into v_status from private.ai_tasks where id = v_legacy_id;
  if v_status <> 'running' then raise exception 'legacy_running_task_changed_after_final_recovery'; end if;

  begin
    insert into private.ai_tasks(title, description, requested_by, assigned_agent_id, attempt_count)
    values ('Attempt ceiling guard', 'Must reject attempts above three.', '00000000-0000-0000-0000-000000000001', 'tester', 4);
    raise exception 'attempt_count_above_three_was_accepted';
  exception when check_violation then
    null;
  end;
end;
$$;

reset role;
select 'EX1 AI worker PostgreSQL integration checks passed' as result;
