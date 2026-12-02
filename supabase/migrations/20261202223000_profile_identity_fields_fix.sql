CREATE OR REPLACE FUNCTION private.guard_profile_unique_values()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_value text;
  v_normalized text;
  v_field text;
BEGIN
  IF tg_op = 'INSERT' OR new.display_name IS DISTINCT FROM old.display_name THEN
    v_field := 'display_name';
    v_value := new.display_name;
    v_normalized := lower(pg_catalog.regexp_replace(pg_catalog.replace(pg_catalog.replace(pg_catalog.translate(pg_catalog.btrim(coalesce(v_value,'')), 'يك', 'یک'), pg_catalog.chr(8204), ''), pg_catalog.chr(8203), ''), '[[:space:]]+', ' ', 'g'));
    IF v_normalized <> '' THEN
      PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('ex1-profile:'||v_field||':'||v_normalized,0));
      IF EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id <> new.id
          AND lower(pg_catalog.regexp_replace(pg_catalog.replace(pg_catalog.replace(pg_catalog.translate(pg_catalog.btrim(coalesce(p.display_name,'')), 'يك', 'یک'), pg_catalog.chr(8204), ''), pg_catalog.chr(8203), ''), '[[:space:]]+', ' ', 'g')) = v_normalized
      ) THEN
        RAISE unique_violation USING message='EX1_DUPLICATE_DISPLAY_NAME';
      END IF;
    END IF;
  END IF;

  IF tg_op = 'INSERT' OR new.username IS DISTINCT FROM old.username THEN
    v_field := 'username';
    v_value := new.username;
    v_normalized := lower(pg_catalog.regexp_replace(pg_catalog.replace(pg_catalog.replace(pg_catalog.translate(pg_catalog.btrim(coalesce(v_value,'')), 'يك', 'یک'), pg_catalog.chr(8204), ''), pg_catalog.chr(8203), ''), '[[:space:]]+', ' ', 'g'));
    IF v_normalized <> '' THEN
      PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('ex1-profile:'||v_field||':'||v_normalized,0));
      IF EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id <> new.id
          AND lower(pg_catalog.regexp_replace(pg_catalog.replace(pg_catalog.replace(pg_catalog.translate(pg_catalog.btrim(coalesce(p.username,'')), 'يك', 'یک'), pg_catalog.chr(8204), ''), pg_catalog.chr(8203), ''), '[[:space:]]+', ' ', 'g')) = v_normalized
      ) THEN
        RAISE unique_violation USING message='EX1_DUPLICATE_USERNAME';
      END IF;
    END IF;
  END IF;

  IF tg_op = 'INSERT' OR new.game_uid IS DISTINCT FROM old.game_uid THEN
    v_field := 'game_uid';
    v_value := new.game_uid;
    v_normalized := lower(pg_catalog.regexp_replace(pg_catalog.replace(pg_catalog.replace(pg_catalog.translate(pg_catalog.btrim(coalesce(v_value,'')), 'يك', 'یک'), pg_catalog.chr(8204), ''), pg_catalog.chr(8203), ''), '[[:space:]]+', ' ', 'g'));
    IF v_normalized <> '' THEN
      PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('ex1-profile:'||v_field||':'||v_normalized,0));
      IF EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id <> new.id
          AND lower(pg_catalog.regexp_replace(pg_catalog.replace(pg_catalog.replace(pg_catalog.translate(pg_catalog.btrim(coalesce(p.game_uid,'')), 'يك', 'یک'), pg_catalog.chr(8204), ''), pg_catalog.chr(8203), ''), '[[:space:]]+', ' ', 'g')) = v_normalized
      ) THEN
        RAISE unique_violation USING message='EX1_DUPLICATE_GAME_UID';
      END IF;
    END IF;
  END IF;

  -- Call of Duty display names are not unique identifiers. The numeric game UID
  -- is the unique COD identity; EX1 display_name/username remain independently unique.
  RETURN new;
END;
$function$;
