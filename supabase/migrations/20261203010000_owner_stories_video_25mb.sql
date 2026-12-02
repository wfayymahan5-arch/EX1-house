-- Allow owner-only EX1 stories to store image and short video media up to 25 MiB.
-- Keep the bucket private; reads continue through signed URLs and existing RLS policies.
update storage.buckets
set file_size_limit = 26214400,
    allowed_mime_types = array['image/jpeg','image/png','image/webp','video/mp4','video/webm']
where id = 'social-media';

do $$
begin
  if not found then
    raise exception 'Required storage bucket social-media does not exist';
  end if;
end $$;
