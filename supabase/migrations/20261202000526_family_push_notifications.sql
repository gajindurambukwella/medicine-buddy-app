-- Store family-device push tokens outside the mobile client’s readable data.
create table if not exists public.family_push_devices (
  fcm_token text primary key
    check (length(fcm_token) between 20 and 4096),
  user_id uuid not null references auth.users(id) on delete cascade,
  language text not null default 'en'
    check (language in ('en', 'si', 'ta')),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);

alter table public.family_push_devices enable row level security;
revoke all on public.family_push_devices from public, anon, authenticated;
grant select, insert, update, delete on public.family_push_devices to service_role;

create or replace function public.register_family_push_device(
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

  -- A token belongs to one active family account at a time. This also handles
  -- a shared phone being signed out and used by another caregiver.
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

create or replace function public.remove_family_push_device(p_fcm_token text)
returns void
language sql
security definer
set search_path = ''
as $function$
  delete from public.family_push_devices
  where fcm_token = p_fcm_token and user_id = auth.uid();
$function$;

revoke all on function public.register_family_push_device(text, text) from public, anon;
revoke all on function public.remove_family_push_device(text) from public, anon;
grant execute on function public.register_family_push_device(text, text) to authenticated;
grant execute on function public.remove_family_push_device(text) to authenticated;

-- Private outbox rows let the server deliver dose and pairing alerts even
-- when family apps are closed. They contain only references, not health text.
create table if not exists public.family_notification_outbox (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('dose', 'pairing')),
  event_id uuid unique references public.dose_events(id) on delete cascade,
  pairing_request_id uuid unique references public.pairing_requests(id) on delete cascade,
  attempt_count integer not null default 0 check (attempt_count >= 0),
  next_attempt_at timestamptz not null default now(),
  dispatched_at timestamptz,
  created_at timestamptz not null default now(),
  constraint family_notification_outbox_source_shape check (
    (kind = 'dose' and event_id is not null and pairing_request_id is null)
    or (kind = 'pairing' and event_id is null and pairing_request_id is not null)
  )
);

alter table public.family_notification_outbox enable row level security;
revoke all on public.family_notification_outbox from public, anon, authenticated;
grant select, insert, update, delete on public.family_notification_outbox to service_role;

create index if not exists family_notification_outbox_pending_idx
  on public.family_notification_outbox (next_attempt_at, created_at)
  where dispatched_at is null;

create or replace function public.enqueue_family_dose_notification()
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

create or replace function public.enqueue_family_pairing_notification()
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

drop trigger if exists family_dose_notification_outbox on public.dose_events;
create trigger family_dose_notification_outbox
after insert or update of status on public.dose_events
for each row execute function public.enqueue_family_dose_notification();

drop trigger if exists family_pairing_notification_outbox on public.pairing_requests;
create trigger family_pairing_notification_outbox
after insert on public.pairing_requests
for each row execute function public.enqueue_family_pairing_notification();
