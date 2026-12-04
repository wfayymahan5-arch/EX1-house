
create or replace function private.is_ex1_staff(p_user_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
 select exists(select 1 from private.system_owner so where so.singleton is true and so.user_id=p_user_id)
 or exists(select 1 from private.admin_user_roles ar where ar.user_id=p_user_id and ar.is_active is true);
$$;

create or replace function public.ex1_public_player_directory(p_user_ids uuid[] default null,p_search text default null,p_limit integer default 50)
returns table(id uuid,display_name text,username text,avatar_url text,cover_url text,is_staff boolean,badge_type text)
language plpgsql stable security definer set search_path = ''
as $$
begin
 if coalesce(array_length(p_user_ids,1),0)>100 then raise exception 'At most 100 user ids may be requested' using errcode='22023'; end if;
 return query
 select p.id,p.display_name,p.username,p.avatar_url,p.cover_url,private.is_ex1_staff(p.id),
 case when exists(select 1 from private.system_owner so where so.singleton is true and so.user_id=p.id) then 'owner'::text
      when exists(select 1 from private.admin_user_roles ar where ar.user_id=p.id and ar.is_active is true) then 'manager'::text else null::text end
 from public.profiles p
 where not private.is_user_banned(p.id)
 and (p_user_ids is null or p.id=any(p_user_ids))
 and (nullif(trim(p_search),'') is null or coalesce(p.display_name,'') ilike '%'||trim(p_search)||'%' or coalesce(p.username,'') ilike '%'||trim(p_search)||'%')
 order by private.is_ex1_staff(p.id),coalesce(p.display_name,p.username,'')
 limit greatest(1,least(coalesce(p_limit,50),50));
end;
$$;

create or replace function public.ex1_public_player_profile(p_user_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare result jsonb;
begin
 if (select auth.uid()) is null or p_user_id is null or private.is_user_banned(p_user_id) or private.is_ex1_staff(p_user_id) then return null; end if;
 with stats as (
  select r.user_id,count(*)::integer matches,coalesce(sum(r.kills),0)::bigint kills,
   count(*) filter(where r.placement=1)::integer wins,count(*) filter(where r.placement between 1 and 3)::integer top_three,
   coalesce(sum(r.points),0)::bigint points,
   (count(*)*10+coalesce(sum(r.kills),0)*2+coalesce(sum(r.points),0)*0.25+
    sum(case when r.placement=1 then 35 when r.placement=2 then 24 when r.placement=3 then 17 when r.placement between 4 and 10 then 8 else 0 end))::numeric rating
  from public.tournament_player_results r group by r.user_id
 ), ranked as (select s.user_id,row_number() over(order by s.rating desc,s.user_id)::integer rank from stats s),
 follow_counts as (
  select count(*) filter(where f.followed_id=p_user_id and f.status='accepted')::integer followers,
         count(*) filter(where f.follower_id=p_user_id and f.status='accepted')::integer following
  from public.user_follows f
 )
 select jsonb_build_object('id',p.id,'display_name',p.display_name,'username',p.username,'avatar_url',p.avatar_url,'cover_url',p.cover_url,'game_name',p.game_name,
  'matches',coalesce(s.matches,0),'kills',coalesce(s.kills,0),'wins',coalesce(s.wins,0),'top_three',coalesce(s.top_three,0),'points',coalesce(s.points,0),'rank',coalesce(r.rank,0),'followers',fc.followers,'following',fc.following)
 into result
 from public.profiles p left join stats s on s.user_id=p.id left join ranked r on r.user_id=p.id cross join follow_counts fc
 where p.id=p_user_id;
 return result;
end;
$$;

drop policy if exists "Signed-in users can view non-banned profiles" on public.profiles;
create policy "Users can view own or public non-staff profiles" on public.profiles for select to authenticated
using(id=(select auth.uid()) or (not private.is_user_banned(id) and not private.is_ex1_staff(id)));

drop policy if exists "Non-banned creators can add members after mutual follow" on public.social_conversation_members;
create policy "Non-banned creators can add ordinary members after mutual follow" on public.social_conversation_members for insert to authenticated
with check(
 not private.is_user_banned((select auth.uid()))
 and exists(select 1 from public.social_conversations c where c.id=social_conversation_members.conversation_id and c.created_by=(select auth.uid()))
 and (user_id=(select auth.uid()) or (
  not private.is_ex1_staff(user_id)
  and exists(select 1 from public.user_follows f1 join public.user_follows f2 on f2.follower_id=f1.followed_id and f2.followed_id=f1.follower_id
   where f1.follower_id=(select auth.uid()) and f1.followed_id=social_conversation_members.user_id and f1.status='accepted' and f2.status='accepted')
  and not private.social_pair_is_blocked((select auth.uid()),user_id)
 ))
);

grant execute on function public.ex1_public_player_directory(uuid[],text,integer) to authenticated;
grant execute on function public.ex1_public_player_profile(uuid) to authenticated;
