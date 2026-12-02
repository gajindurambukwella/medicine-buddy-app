-- Keep elevated helper routines out of the PostgREST-exposed public schema.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

drop trigger if exists family_dose_notification_outbox on public.dose_events;
drop trigger if exists family_pairing_notification_outbox on public.pairing_requests;

drop function if exists public.enqueue_family_dose_notification();
drop function if exists public.enqueue_family_pairing_notification();

create or replace function private.enqueue_family_dose_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.status in ('not_taken', 'missed')
     and (tg_op = 'INSERT' or old.status is distinct from new.status) then
    insert into public.family_notification_outbox (kind, event_id)
    values ('dose', new.id)
    on conflict (event_id) do nothing;
  end if;
  return new;
end;
$function$;

create or replace function private.enqueue_family_pairing_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.status = 'pending' then
    insert into public.family_notification_outbox (kind, pairing_request_id)
    values ('pairing', new.id)
    on conflict (pairing_request_id) do nothing;
  end if;
  return new;
end;
$function$;

revoke all on function private.enqueue_family_dose_notification() from public, anon, authenticated;
revoke all on function private.enqueue_family_pairing_notification() from public, anon, authenticated;

create trigger family_dose_notification_outbox
after insert or update of status on public.dose_events
for each row execute function private.enqueue_family_dose_notification();

create trigger family_pairing_notification_outbox
after insert on public.pairing_requests
for each row execute function private.enqueue_family_pairing_notification();

create or replace function private.register_family_push_device(
  p_fcm_token text,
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
  if p_fcm_token is null or length(p_fcm_token) not between 20 and 4096
     or p_fcm_token <> btrim(p_fcm_token) then
    raise exception using errcode = '22023', message = 'Invalid push token';
  end if;

  delete from public.family_push_devices
  where fcm_token = p_fcm_token and user_id <> requester_id;

  insert into public.family_push_devices (fcm_token, user_id, language)
  values (p_fcm_token, requester_id, selected_language)
  on conflict (fcm_token) do update
    set user_id = excluded.user_id,
        language = excluded.language,
        last_seen_at = now();
end;
$function$;

create or replace function private.remove_family_push_device(p_fcm_token text)
returns void
language sql
security definer
set search_path = ''
as $function$
  delete from public.family_push_devices
  where fcm_token = p_fcm_token and user_id = auth.uid();
$function$;

revoke all on function private.register_family_push_device(text, text) from public, anon;
revoke all on function private.remove_family_push_device(text) from public, anon;
grant execute on function private.register_family_push_device(text, text) to authenticated;
grant execute on function private.remove_family_push_device(text) to authenticated;

create or replace function public.register_family_push_device(
  p_fcm_token text,
  p_language text default 'en'
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  perform private.register_family_push_device(p_fcm_token, p_language);
end;
$function$;

create or replace function public.remove_family_push_device(p_fcm_token text)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  perform private.remove_family_push_device(p_fcm_token);
end;
$function$;

revoke all on function public.register_family_push_device(text, text) from public, anon;
revoke all on function public.remove_family_push_device(text) from public, anon;
grant execute on function public.register_family_push_device(text, text) to authenticated;
grant execute on function public.remove_family_push_device(text) to authenticated;
