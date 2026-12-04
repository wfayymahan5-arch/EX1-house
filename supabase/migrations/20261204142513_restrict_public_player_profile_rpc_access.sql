
create or replace function public.ex1_public_player_directory(p_user_ids uuid[] default null,p_search text default null,p_limit integer default 50)
returns table(id uuid,display_name text,username text,avatar_url text,cover_url text,is_staff boolean,badge_type text)
language plpgsql stable security definer set search_path = ''
as $$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if coalesce(array_length(p_user_ids,1),0)>100 then raise exception 'At most 100 user ids may be requested' using errcode='22023'; end if;
 return query
 select p.id,p.display_name,p.username,p.avatar_url,p.cover_url,private.is_ex1_staff(p.id),
 case when exists(select 1 from private.system_owner so where so.singleton is true and so.user_id=p.id) then 'owner'::text
      when exists(select 1 from private.admin_user_roles ar where ar.user_id=p.id and ar.is_active is true) then 'manager'::text else null::text end
 from public.profiles p where not private.is_user_banned(p.id)
 and (p_user_ids is null or p.id=any(p_user_ids))
 and (nullif(trim(p_search),'') is null or coalesce(p.display_name,'') ilike '%'||trim(p_search)||'%' or coalesce(p.username,'') ilike '%'||trim(p_search)||'%')
 order by private.is_ex1_staff(p.id),coalesce(p.display_name,p.username,'')
 limit greatest(1,least(coalesce(p_limit,50),50));
end;
$$;
revoke all on function public.ex1_public_player_directory(uuid[],text,integer) from public,anon;
revoke all on function public.ex1_public_player_profile(uuid) from public,anon;
grant execute on function public.ex1_public_player_directory(uuid[],text,integer) to authenticated;
grant execute on function public.ex1_public_player_profile(uuid) to authenticated;
revoke all on function private.is_ex1_staff(uuid) from public,anon;
grant execute on function private.is_ex1_staff(uuid) to authenticated;
