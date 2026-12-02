-- EX1 LEGEND: stories are an owner-only broadcast channel.
-- All authenticated accounts may view the owner's active stories; no other
-- account (including managers) may publish, update, or delete stories.

DROP POLICY IF EXISTS "Authors or moderators can remove stories" ON public.social_stories;
DROP POLICY IF EXISTS "Users can view active stories and moderators can review" ON public.social_stories;
DROP POLICY IF EXISTS "EX1 owner can publish stories" ON public.social_stories;
DROP POLICY IF EXISTS "EX1 owner can update stories" ON public.social_stories;
DROP POLICY IF EXISTS "EX1 owner can delete stories" ON public.social_stories;
DROP POLICY IF EXISTS "EX1 accounts can view owner stories" ON public.social_stories;

CREATE POLICY "EX1 accounts can view owner stories"
ON public.social_stories
FOR SELECT
TO authenticated
USING (
  public.is_current_user_owner()
  OR (
    user_id = (SELECT so.user_id FROM private.system_owner so WHERE so.singleton IS TRUE)
    AND status = 'published'
    AND expires_at > now()
  )
);

CREATE POLICY "EX1 owner can publish stories"
ON public.social_stories
FOR INSERT
TO authenticated
WITH CHECK (
  public.is_current_user_owner()
  AND user_id = (SELECT auth.uid())
);

CREATE POLICY "EX1 owner can update stories"
ON public.social_stories
FOR UPDATE
TO authenticated
USING (
  public.is_current_user_owner()
  AND user_id = (SELECT auth.uid())
)
WITH CHECK (
  public.is_current_user_owner()
  AND user_id = (SELECT auth.uid())
);

CREATE POLICY "EX1 owner can delete stories"
ON public.social_stories
FOR DELETE
TO authenticated
USING (
  public.is_current_user_owner()
  AND user_id = (SELECT auth.uid())
);

CREATE OR REPLACE FUNCTION private.enforce_owner_story_lifetime()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_current_user_owner()
     OR NEW.user_id IS DISTINCT FROM (SELECT auth.uid()) THEN
    RAISE EXCEPTION 'Only the EX1 owner can publish stories'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    NEW.created_at := OLD.created_at;
  ELSE
    NEW.created_at := COALESCE(NEW.created_at, now());
  END IF;

  NEW.expires_at := NEW.created_at + interval '24 hours';
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_ex1_owner_story_lifetime ON public.social_stories;
CREATE TRIGGER trg_ex1_owner_story_lifetime
BEFORE INSERT OR UPDATE ON public.social_stories
FOR EACH ROW
EXECUTE FUNCTION private.enforce_owner_story_lifetime();

DROP POLICY IF EXISTS "EX1 owner uploads stories only" ON storage.objects;
DROP POLICY IF EXISTS "EX1 owner deletes stories only" ON storage.objects;

CREATE POLICY "EX1 owner uploads stories only"
ON storage.objects
FOR INSERT
TO authenticated
WITH CHECK (
  bucket_id = 'social-media'
  AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
  AND (storage.foldername(name))[2] = 'stories'
  AND public.is_current_user_owner()
);

CREATE POLICY "EX1 owner deletes stories only"
ON storage.objects
FOR DELETE
TO authenticated
USING (
  bucket_id = 'social-media'
  AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
  AND (storage.foldername(name))[2] = 'stories'
  AND public.is_current_user_owner()
);

COMMENT ON FUNCTION private.enforce_owner_story_lifetime() IS
  'Restricts social stories to the system owner and fixes their lifetime at exactly 24 hours.';
