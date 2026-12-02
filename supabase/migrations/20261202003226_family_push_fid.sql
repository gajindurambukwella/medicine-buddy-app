-- Store Firebase Installation IDs (FIDs) for direct-send family notifications.
-- Remove the wrappers first because they depend on the private helpers.
drop function if exists public.register_family_push_device(text, text);
drop function if exists public.remove_family_push_device(text);
drop function if exists private.register_family_push_device(text, text);
drop function if exists private.remove_family_push_device(text);

alter table public.family_push_devices
  rename column fcm_token to firebase_installation_id;

create or replace function private.register_family_push_device(
  p_installation_id text,
  p_language text default 'en'
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  requester_id uuid := auth.uid();
  selected_language text := case when p_language in ('en', 'si', 'ta') then p_language else 'en' end;
begin
  if requester_id is null or coalesce(auth.jwt() ->> 'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = 'Family sign-in required';
  end if;
  if p_installation_id is null or length(p_installation_id) not between 20 and 4096
     or p_installation_id <> btrim(p_installation_id) then
    raise exception using errcode = '22023', message = 'Invalid installation ID';
  end if;

  delete from public.family_push_devices
  where firebase_installation_id = p_installation_id and user_id <> requester_id;

  insert into public.family_push_devices (firebase_installation_id, user_id, language)
  values (p_installation_id, requester_id, selected_language)
  on conflict (firebase_installation_id) do update
    set user_id = excluded.user_id,
        language = excluded.language,
        last_seen_at = now();
end;
$function$;

create or replace function private.remove_family_push_device(p_installation_id text)
returns void
language sql
security definer
set search_path = ''
as $function$
  delete from public.family_push_devices
  where firebase_installation_id = p_installation_id and user_id = auth.uid();
$function$;

revoke all on function private.register_family_push_device(text, text) from public, anon, authenticated;
revoke all on function private.remove_family_push_device(text) from public, anon, authenticated;
grant execute on function private.register_family_push_device(text, text) to authenticated;
grant execute on function private.remove_family_push_device(text) to authenticated;

create or replace function public.register_family_push_device(
  p_installation_id text,
  p_language text default 'en'
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  perform private.register_family_push_device(p_installation_id, p_language);
end;
$function$;

create or replace function public.remove_family_push_device(p_installation_id text)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  perform private.remove_family_push_device(p_installation_id);
end;
$function$;

revoke all on function public.register_family_push_device(text, text) from public, anon;
revoke all on function public.remove_family_push_device(text) from public, anon;
grant execute on function public.register_family_push_device(text, text) to authenticated;
grant execute on function public.remove_family_push_device(text) to authenticated;
