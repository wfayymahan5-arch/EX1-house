-- EX1 LEGEND: only the explicitly safe, read-only agent set may enter automatic execution.\n-- All other agents remain in owner review until their dedicated workflows are implemented and tested.\nCREATE OR REPLACE FUNCTION public.ai_agent_create_task_for_owner(p_user_id uuid, p_title text, p_description text, p_priority text DEFAULT 'normal'::text, p_requested_agent_id text DEFAULT 'manager'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_task private.ai_tasks%rowtype;
  v_agent_id text;
  v_agent_name text;
  v_needs_approval boolean;
  v_count integer;
  v_plan jsonb;
begin
  if p_user_id is null or not public.is_system_owner(p_user_id) then
    raise exception 'owner_only' using errcode = '42501';
  end if;

  if p_title is null or char_length(btrim(p_title)) < 3 or char_length(p_title) > 140
     or char_length(coalesce(p_description, '')) > 4000 then
    raise exception 'invalid_task_input' using errcode = '22023';
  end if;

  select count(*) into v_count
  from private.ai_tasks
  where requested_by = p_user_id
    and created_at >= now() - interval '24 hours';

  if v_count >= 20 then
    raise exception 'daily_task_limit' using errcode = '54000';
  end if;

  select id, name_fa into v_agent_id, v_agent_name
  from private.ai_agents
  where id = coalesce(nullif(p_requested_agent_id, ''), 'manager')
    and enabled = true
  limit 1;

  if v_agent_id is null then
    v_agent_id := 'manager';
    select name_fa into v_agent_name
    from private.ai_agents where id = 'manager' and enabled = true;
  end if;

  v_needs_approval := (
    v_agent_id not in ('tester','security','daily','analytics')
    or (
      coalesce(p_title, '') || ' ' || coalesce(p_description, '')
    ) ~* '(stars?|ستاره|کیف.?پول|wallet|پاداش|جایزه|prize|reward|payment|credit|debit|پرداخت|واریز|برداشت|کسر موجودی|ثبت.?نام|registration|signup|مسابقه|tournament|room|روم|نتیجه|result|(^|[^[:alnum:]_])ban([^[:alnum:]_]|$)|moderation|مسدود|حذف کاربر|انتشار|deploy|دیپلوی|تغییر رمز|تغییر دسترسی|account|حساب کاربر|حذف|پاک.?کردن|بن|اخراج|کسر|افزایش موجودی|تغییر موجودی|تغییر دیتابیس|استقرار)'
  );

  insert into private.ai_tasks (
    title, description, requested_by, assigned_agent_id, status, priority,
    progress, plan, model_name
  ) values (
    btrim(p_title), coalesce(p_description, ''),
    p_user_id, v_agent_id,
    case when v_needs_approval then 'awaiting_approval' else 'queued' end,
    case when p_priority in ('normal','high','urgent') then p_priority else 'normal' end,
    0, v_plan, 'rules-only-no-external-ai'
  )
  returning * into v_task;

  insert into private.ai_task_events (task_id, agent_id, event_type, message_fa, details)
  values
    (v_task.id, 'manager', 'created', 'درخواست دریافت و توسط مدیر مرکزی دسته‌بندی شد.',
     jsonb_build_object('assigned_agent_id', v_agent_id, 'priority', v_task.priority, 'provider', 'rules-only')),
    (v_task.id, v_agent_id,
     case when v_needs_approval then 'approval_requested' else 'planned' end,
     case when v_needs_approval
       then 'این درخواست می‌تواند روی داده‌ها یا دسترسی‌ها اثر حساس داشته باشد؛ فقط برای بازبینی مالک علامت‌گذاری شد و اجرا نمی‌شود.'
       else 'عامل تخصصی انتخاب شد و طرح اولیه ثبت شد؛ اجرای واقعی هنوز فعال نیست.'
     end,
     jsonb_build_object('plan', v_plan, 'execution_started', false));

  if v_needs_approval then
    insert into private.ai_approval_requests (
      task_id, agent_id, action_type, summary_fa, proposed_change, status
    ) values (
      v_task.id, v_agent_id, 'manual_review_only',
      'درخواست نیازمند بازبینی مالک است؛ هیچ اقدام خودکاری انجام نمی‌شود.',
      jsonb_build_object(
        'requested_title', btrim(p_title),
        'requested_description', coalesce(p_description, ''),
        'execution_allowed', false
      ),
      'pending'
    );
  end if;

  return jsonb_build_object(
    'task', to_jsonb(v_task),
    'assigned_agent_id', v_agent_id,
    'approval_required', v_needs_approval,
    'execution_started', false,
    'message', case when v_needs_approval
      then 'وظیفه برای بازبینی مالک ثبت شد؛ هیچ تغییری اجرا نشده است.'
      else 'وظیفه در صف ثبت شد؛ هنوز اجرا نشده و گزارش پیشرفت ساختگی تولید نمی‌شود.'
    end
  );
end;
$function$
;\n