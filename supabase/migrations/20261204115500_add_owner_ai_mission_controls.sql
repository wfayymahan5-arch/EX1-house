create or replace function public.ai_mission_list_for_owner(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if p_user_id is null or not public.is_system_owner(p_user_id) then
    raise exception 'owner_only' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'missions', coalesce((
      select jsonb_agg(to_jsonb(m) order by m.created_at desc)
      from (
        select id, mission_type, title, description, assigned_agent_ids,
               schedule_kind, schedule_timezone, run_at_local, next_run_at,
               last_run_at, enabled, created_at, updated_at
        from private.ai_missions order by created_at desc
      ) m
    ), '[]'::jsonb),
    'runs', coalesce((
      select jsonb_agg(to_jsonb(r) order by r.started_at desc)
      from (
        select id, mission_id, task_id, scheduled_for, status, started_at,
               finished_at, findings_count, summary_fa, error_message
        from private.ai_mission_runs order by started_at desc limit 30
      ) r
    ), '[]'::jsonb),
    'findings', coalesce((
      select jsonb_agg(to_jsonb(f) order by f.detected_at desc)
      from (
        select id, run_id, ledger_id, account_id, user_id, rule_code,
               severity, reason_fa, evidence, detected_at
        from private.ai_wallet_audit_findings order by detected_at desc limit 50
      ) f
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$function$;

create or replace function public.ai_mission_set_enabled_for_owner(
  p_user_id uuid, p_mission_id uuid, p_enabled boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_mission private.ai_missions%rowtype;
  v_next_local timestamp;
begin
  if p_user_id is null or not public.is_system_owner(p_user_id) then
    raise exception 'owner_only' using errcode = '42501';
  end if;
  if p_mission_id is null or p_enabled is null then
    raise exception 'invalid_mission_input' using errcode = '22023';
  end if;

  select * into v_mission from private.ai_missions where id = p_mission_id for update;
  if not found then raise exception 'mission_not_found' using errcode = 'P0002'; end if;

  if p_enabled then
    v_next_local := (now() at time zone v_mission.schedule_timezone)::date + v_mission.run_at_local;
    if (v_next_local at time zone v_mission.schedule_timezone) <= now() then
      v_next_local := v_next_local + interval '1 day';
    end if;
  end if;

  update private.ai_missions
  set enabled = p_enabled,
      next_run_at = case when p_enabled then v_next_local at time zone v_mission.schedule_timezone else next_run_at end,
      updated_at = now()
  where id = p_mission_id
  returning * into v_mission;

  return jsonb_build_object(
    'ok', true, 'enabled', v_mission.enabled, 'next_run_at', v_mission.next_run_at,
    'message_fa', case when v_mission.enabled then 'مأموریت فعال شد و در زمان‌بندی بعدی اجرا می‌شود.'
                       else 'مأموریت متوقف شد؛ اجرای خودکار جدیدی انجام نمی‌شود.' end
  );
end;
$function$;

revoke all on function public.ai_mission_list_for_owner(uuid) from public, anon, authenticated;
revoke all on function public.ai_mission_set_enabled_for_owner(uuid,uuid,boolean) from public, anon, authenticated;
grant execute on function public.ai_mission_list_for_owner(uuid) to service_role;
grant execute on function public.ai_mission_set_enabled_for_owner(uuid,uuid,boolean) to service_role;
