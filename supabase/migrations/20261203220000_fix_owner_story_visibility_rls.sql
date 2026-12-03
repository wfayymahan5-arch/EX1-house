-- Fix owner-story visibility for authenticated accounts.
-- The old RLS policy selected directly from private.system_owner, but
-- authenticated has no SELECT privilege on that internal table (403 / 42501).
-- Keep the table private and expose only a narrowly scoped boolean helper.

CREATE OR REPLACE FUNCTION private.is_owner_story_author(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
     AND EXISTS (
       SELECT 1
       FROM private.system_owner so
       WHERE so.singleton IS TRUE
         AND so.user_id = p_user_id
     );
$function$;

REVOKE ALL ON FUNCTION private.is_owner_story_author(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_owner_story_author(uuid) TO authenticated;

DROP POLICY IF EXISTS "EX1 accounts can view owner stories" ON public.social_stories;

CREATE POLICY "EX1 accounts can view owner stories"
ON public.social_stories
FOR SELECT
TO authenticated
USING (
  private.is_current_user_owner()
  OR (
    (SELECT private.is_owner_story_author(user_id))
    AND status = 'published'
    AND expires_at > now()
  )
);

COMMENT ON FUNCTION private.is_owner_story_author(uuid) IS
  'Private RLS helper: authenticated users may verify only whether a story author is the configured EX1 owner; does not expose private.system_owner.';
