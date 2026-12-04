-- EX1 now uses direct follows instead of follow requests.
update public.user_follows
set status='accepted', updated_at=now()
where status='pending';

alter table public.user_follows
  alter column status set default 'accepted';

drop policy if exists "Users can request follows" on public.user_follows;
create policy "Users can directly follow ordinary and staff accounts"
on public.user_follows for insert to authenticated
with check (
 follower_id=(select auth.uid())
 and followed_id<>(select auth.uid())
 and status='accepted'
 and not private.social_pair_is_blocked(follower_id,followed_id)
);
