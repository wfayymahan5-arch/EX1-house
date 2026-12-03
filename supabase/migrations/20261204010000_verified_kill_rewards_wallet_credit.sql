create or replace function private.credit_room_kill_reward(
 p_room_id uuid, p_user_id uuid, p_kills integer, p_official_result_id uuid, p_actor_id uuid
) returns bigint language plpgsql security definer set search_path = '' as $function$
declare v_account_id uuid; v_balance bigint; v_amount bigint; v_key text; v_existing private.wallet_ledger%rowtype;
begin
 if p_room_id is null or p_user_id is null or p_official_result_id is null or p_kills is null or p_kills<0 or p_kills>1000 then
  raise exception 'invalid_kill_reward_input' using errcode='22023';
 end if;
 v_amount:=p_kills::bigint*10;
 if v_amount=0 then return 0; end if;
 v_key:='room-kill-reward:'||p_official_result_id::text;
 insert into private.wallet_accounts(user_id) values(p_user_id) on conflict(user_id) do nothing;
 select id into v_account_id from private.wallet_accounts where user_id=p_user_id for update;
 if v_account_id is null then raise exception 'wallet_account_missing'; end if;
 select * into v_existing from private.wallet_ledger where idempotency_key=v_key;
 if found then
  if v_existing.account_id=v_account_id and v_existing.entry_type='credit' and v_existing.amount_units=v_amount
   and v_existing.reference_type='tournament_room_result' and v_existing.reference_id=p_official_result_id::text then return v_amount; end if;
  raise exception 'kill_reward_idempotency_conflict';
 end if;
 select coalesce(sum(case when entry_type='credit' then amount_units else -amount_units end),0)::bigint into v_balance
 from private.wallet_ledger where account_id=v_account_id;
 insert into private.wallet_ledger(account_id,entry_type,amount_units,balance_after_units,reason,idempotency_key,reference_type,reference_id,created_by)
 values(v_account_id,'credit',v_amount,v_balance+v_amount,'پاداش کیل روم: '||p_kills::text||' کیل × ۱۰ استارز',v_key,'tournament_room_result',p_official_result_id::text,p_actor_id);
 return v_amount;
end;
$function$;
revoke all on function private.credit_room_kill_reward(uuid,uuid,integer,uuid,uuid) from public,anon,authenticated;

create or replace function private.approve_room_result_candidate(
 p_candidate_id uuid,p_matched_user_id uuid,p_placement integer,p_kills integer,p_reviewer_note text default null
) returns uuid language plpgsql security definer set search_path = '' as $function$
declare
 v_reviewer uuid:=auth.uid(); v_candidate private.room_result_candidates%rowtype;
 v_batch private.room_result_batches%rowtype; v_room public.tournament_rooms%rowtype;
 v_game_uid text; v_uid_matches integer; v_result_id uuid;
begin
 if v_reviewer is null or not private.has_permission('results.manage') then raise exception 'not_authorized' using errcode='42501'; end if;
 if p_placement is null or p_placement<1 or p_placement>1000 or p_kills is null or p_kills<0 or p_kills>1000 then raise exception 'invalid_result_values' using errcode='22023'; end if;
 select * into v_candidate from private.room_result_candidates where id=p_candidate_id for update;
 if not found then raise exception 'candidate_not_found' using errcode='P0002'; end if;
 select * into v_batch from private.room_result_batches where id=v_candidate.batch_id for update;
 if not found then raise exception 'batch_not_found' using errcode='P0002'; end if;
 if v_batch.uploaded_by=v_reviewer then raise exception 'uploader_cannot_approve_own_batch' using errcode='42501'; end if;
 if v_candidate.review_status='approved' and v_candidate.official_result_id is not null then return v_candidate.official_result_id; end if;
 if v_candidate.review_status not in ('pending','needs_manual_match') then raise exception 'candidate_not_pending' using errcode='22023'; end if;
 select * into v_room from public.tournament_rooms where id=v_batch.room_id;
 if not found or (v_room.status<>'completed' and (v_room.ends_at is null or v_room.ends_at>now())) then raise exception 'room_not_completed' using errcode='22023'; end if;
 select p.game_uid into v_game_uid from public.profiles p where p.id=p_matched_user_id;
 if v_candidate.game_uid is null or btrim(v_candidate.game_uid)='' or v_game_uid is null or btrim(v_game_uid)<>btrim(v_candidate.game_uid) then raise exception 'game_uid_mismatch' using errcode='22023'; end if;
 select count(*) into v_uid_matches from public.profiles p where btrim(p.game_uid)=btrim(v_candidate.game_uid);
 if v_uid_matches<>1 then raise exception 'game_uid_not_unique' using errcode='22023'; end if;
 if not exists(select 1 from public.tournament_room_registrations rr where rr.room_id=v_batch.room_id and rr.user_id=p_matched_user_id and rr.status='approved')
 and not exists(select 1 from private.tournament_room_solo_queue q where q.room_id=v_batch.room_id and q.user_id=p_matched_user_id and q.status in ('waiting','matched')) then
  raise exception 'user_not_registered_for_room' using errcode='42501';
 end if;
 insert into public.tournament_player_results(tournament_id,room_id,user_id,placement,kills,points)
 values(v_room.tournament_id,v_batch.room_id,p_matched_user_id,p_placement,p_kills,0) returning id into v_result_id;
 perform private.credit_room_kill_reward(v_batch.room_id,p_matched_user_id,p_kills,v_result_id,v_reviewer);
 update private.room_result_candidates set matched_user_id=p_matched_user_id,placement=p_placement,kills=p_kills,review_status='approved',official_result_id=v_result_id where id=p_candidate_id;
 update private.room_result_batches b set status=case
  when exists(select 1 from private.room_result_candidates c where c.batch_id=b.id and c.review_status in ('pending','needs_manual_match')) then 'review_required'
  when exists(select 1 from private.room_result_candidates c where c.batch_id=b.id and c.review_status='approved') then 'approved' else 'rejected' end,
  reviewed_by=v_reviewer,reviewed_at=now(),reviewer_note=p_reviewer_note where b.id=v_batch.id;
 insert into private.room_result_review_audit(batch_id,candidate_id,reviewer_id,decision,before_data,after_data,note)
 values(v_batch.id,p_candidate_id,v_reviewer,'approved',
 jsonb_build_object('game_uid',v_candidate.game_uid,'placement',v_candidate.placement,'kills',v_candidate.kills),
 jsonb_build_object('matched_user_id',p_matched_user_id,'placement',p_placement,'kills',p_kills,'official_result_id',v_result_id,'kill_reward_stars',p_kills::bigint*10),p_reviewer_note);
 return v_result_id;
end;
$function$;