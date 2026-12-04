alter table private.ai_task_events
  drop constraint if exists ai_task_events_event_type_check;

alter table private.ai_task_events
  add constraint ai_task_events_event_type_check
  check (event_type = any (array[
    'created'::text,
    'planned'::text,
    'agent_started'::text,
    'progress'::text,
    'agent_completed'::text,
    'approval_requested'::text,
    'approved'::text,
    'rejected'::text,
    'completed'::text,
    'failed'::text,
    'note'::text,
    'owner_approved_review'::text,
    'owner_rejected_review'::text
  ]));