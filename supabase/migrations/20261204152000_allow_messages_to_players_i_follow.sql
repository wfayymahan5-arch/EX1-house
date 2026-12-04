drop policy if exists "Non-banned creators can add ordinary members after mutual follow" on public.social_conversation_members;
create policy "Non-banned creators can add ordinary members they follow"
on public.social_conversation_members for insert to authenticated
with check (
 not private.is_user_banned((select auth.uid()))
 and exists(
  select 1 from public.social_conversations c
  where c.id=social_conversation_members.conversation_id
    and c.created_by=(select auth.uid())
 )
 and (
  user_id=(select auth.uid())
  or (
   not private.is_ex1_staff(user_id)
   and exists(
    select 1 from public.user_follows f
    where f.follower_id=(select auth.uid())
      and f.followed_id=social_conversation_members.user_id
      and f.status='accepted'
   )
   and not private.social_pair_is_blocked((select auth.uid()),user_id)
  )
 )
);
