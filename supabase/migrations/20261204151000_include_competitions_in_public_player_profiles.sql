create or replace function public.ex1_public_player_profile(p_user_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare result jsonb;
begin
 if (select auth.uid()) is null or p_user_id is null or private.is_user_banned(p_user_id) or private.is_ex1_staff(p_user_id) then return null; end if;
 with stats as (
  select r.user_id,count(*)::integer matches,coalesce(sum(r.kills),0)::bigint kills,
   count(*) filter(where r.placement=1)::integer wins,
   count(*) filter(where r.placement between 1 and 3)::integer top_three,
   coalesce(sum(r.points),0)::bigint points,
   (count(*)*10+coalesce(sum(r.kills),0)*2+coalesce(sum(r.points),0)*0.25+
    sum(case when r.placement=1 then 35 when r.placement=2 then 24 when r.placement=3 then 17 when r.placement between 4 and 10 then 8 else 0 end))::numeric rating
  from public.tournament_player_results r group by r.user_id
 ), ranked as (
  select s.user_id,row_number() over(order by s.rating desc,s.user_id)::integer rank from stats s
 ), follow_counts as (
  select count(*) filter(where f.followed_id=p_user_id and f.status='accepted')::integer followers,
         count(*) filter(where f.follower_id=p_user_id and f.status='accepted')::integer following
  from public.user_follows f
 ), competitions as (
  select coalesce(jsonb_agg(jsonb_build_object(
   'title',coalesce(t.title,'مسابقه EX1'),
   'game',t.game,'mode',t.mode,'map',t.map,
   'placement',r.placement,'kills',r.kills,'points',r.points,
   'played_at',r.created_at
  ) order by r.created_at desc),'[]'::jsonb) items
  from public.tournament_player_results r
  left join public.tournaments t on t.id=r.tournament_id
  where r.user_id=p_user_id
 )
 select jsonb_build_object(
  'id',p.id,'display_name',p.display_name,'username',p.username,
  'avatar_url',p.avatar_url,'cover_url',p.cover_url,'game_name',p.game_name,
  'matches',coalesce(s.matches,0),'kills',coalesce(s.kills,0),
  'wins',coalesce(s.wins,0),'top_three',coalesce(s.top_three,0),
  'points',coalesce(s.points,0),'rank',coalesce(r.rank,0),
  'followers',fc.followers,'following',fc.following,
  'competitions',competitions.items
 ) into result
 from public.profiles p
 left join stats s on s.user_id=p.id
 left join ranked r on r.user_id=p.id
 cross join follow_counts fc cross join competitions
 where p.id=p_user_id;
 return result;
end;
$$;
grant execute on function public.ex1_public_player_profile(uuid) to authenticated;
