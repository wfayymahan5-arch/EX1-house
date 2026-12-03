create or replace function public.get_my_registered_room_cards()
returns table (
 room_id uuid,
 slot_number integer,
 registration_status text,
 registered_at timestamptz,
 title text,
 game_mode text,
 starts_at timestamptz,
 ends_at timestamptz,
 room_status text
)
language sql
stable
security definer
set search_path = ''
as $$
 select q.room_id,q.slot_number,q.status,q.created_at,r.title,r.game_mode,r.starts_at,r.ends_at,r.status
 from private.tournament_room_solo_queue q
 join public.tournament_rooms r on r.id=q.room_id
 where auth.uid() is not null and q.user_id=auth.uid() and q.status in ('waiting','matched')
 union all
 select rr.room_id,rr.slot_number,rr.status,rr.registered_at,r.title,r.game_mode,r.starts_at,r.ends_at,r.status
 from public.tournament_room_registrations rr
 join public.tournament_rooms r on r.id=rr.room_id
 where auth.uid() is not null and rr.user_id=auth.uid() and rr.status in ('pending','approved')
 and not exists (select 1 from private.tournament_room_solo_queue q where q.room_id=rr.room_id and q.user_id=rr.user_id and q.status in ('waiting','matched'))
 order by 4 desc;
$$;
revoke all on function public.get_my_registered_room_cards() from public, anon;
grant execute on function public.get_my_registered_room_cards() to authenticated;
comment on function public.get_my_registered_room_cards() is 'Returns only the authenticated user registered room cards from private solo queue and public team registrations; does not expose room credentials.';
