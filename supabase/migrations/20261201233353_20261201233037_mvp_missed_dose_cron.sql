-- Record missed doses on the server so a powered-off elder phone does not
-- depend on a family app being open to create a no-response history entry.

alter table public.dose_events
  alter column responded_at drop not null;

alter table public.dose_events
  add column if not exists responded_by uuid
    references auth.users(id) on delete set null;

alter table public.dose_events
  drop constraint if exists dose_events_status_check;

alter table public.dose_events
  add constraint dose_events_status_check
  check (status in ('taken', 'not_taken', 'missed'));

alter table public.dose_events
  drop constraint if exists dose_events_missed_response_shape;

alter table public.dose_events
  add constraint dose_events_missed_response_shape
  check (
    (status = 'missed' and responded_at is null)
    or (status <> 'missed' and responded_at is not null)
  );

-- Owners, invited family accounts, and the paired elder device may record a
-- dose. This also lets a caregiver mark a dose they observed as taken.
drop policy if exists dose_events_insert on public.dose_events;
create policy dose_events_insert on public.dose_events
  for insert to authenticated with check (
    exists (
      select 1 from public.elder_profiles e
      where e.id = dose_events.elder_id
        and e.owner_id = (select auth.uid())
    ) or exists (
      select 1 from public.family_members f
      where f.elder_id = dose_events.elder_id
        and f.member_id = (select auth.uid())
    ) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id
        and d.auth_user_id = (select auth.uid())
    )
  );

drop policy if exists dose_events_update on public.dose_events;
create policy dose_events_update on public.dose_events
  for update to authenticated
  using (
    exists (
      select 1 from public.elder_profiles e
      where e.id = dose_events.elder_id
        and e.owner_id = (select auth.uid())
    ) or exists (
      select 1 from public.family_members f
      where f.elder_id = dose_events.elder_id
        and f.member_id = (select auth.uid())
    ) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id
        and d.auth_user_id = (select auth.uid())
    )
  )
  with check (
    (
      exists (
        select 1 from public.elder_profiles e
        where e.id = dose_events.elder_id
          and e.owner_id = (select auth.uid())
      ) or exists (
        select 1 from public.family_members f
        where f.elder_id = dose_events.elder_id
          and f.member_id = (select auth.uid())
      ) or exists (
        select 1 from public.elder_devices d
        where d.elder_id = dose_events.elder_id
          and d.auth_user_id = (select auth.uid())
      )
    ) and (responded_by is null or responded_by = (select auth.uid()))
  );

-- A single scoped UPDATE policy avoids duplicate-permissive-policy overhead.
-- Paired elder devices retain the narrow stock_remaining column grant.
drop policy if exists medicines_update on public.medicines;
drop policy if exists medicines_stock_update on public.medicines;
create policy medicines_update on public.medicines
  for update to authenticated
  using (
    owner_id = (select auth.uid())
    or exists (
      select 1 from public.family_members f
      where f.elder_id = medicines.elder_id
        and f.member_id = (select auth.uid())
    )
    or exists (
      select 1 from public.elder_devices d
      where d.elder_id = medicines.elder_id
        and d.auth_user_id = (select auth.uid())
    )
  )
  with check (
    owner_id = (select auth.uid())
    or exists (
      select 1 from public.family_members f
      where f.elder_id = medicines.elder_id
        and f.member_id = (select auth.uid())
    )
    or exists (
      select 1 from public.elder_devices d
      where d.elder_id = medicines.elder_id
        and d.auth_user_id = (select auth.uid())
    )
  );

create or replace function public.mark_missed_dose_events()
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  inserted_count integer;
begin
  with local_now as (
    select now() at time zone 'Asia/Colombo' as local_time
  ), candidate_days as (
    select series.day_start::date as local_day
    from local_now n
    cross join lateral generate_series(
      date_trunc('day', n.local_time) - interval '7 days',
      date_trunc('day', n.local_time),
      interval '1 day'
    ) as series(day_start)
  ), due_schedules as (
    select
      s.elder_id,
      s.medicine_id,
      s.id as schedule_id,
      ((d.local_day + s.time_local) at time zone 'Asia/Colombo') as due_at
    from public.medicine_schedules s
    join public.medicines m
      on m.id = s.medicine_id and m.elder_id = s.elder_id
    cross join candidate_days d
    where s.is_active
      and m.is_active
      and d.local_day >= s.start_date
      and (s.end_date is null or d.local_day <= s.end_date)
      and extract(isodow from d.local_day)::smallint = any(s.days_of_week)
  )
  insert into public.dose_events (
    elder_id, medicine_id, schedule_id, due_at, status, responded_at
  )
  select elder_id, medicine_id, schedule_id, due_at, 'missed', null
  from due_schedules
  where due_at <= now() - interval '30 minutes'
    and due_at > now() - interval '8 days'
  on conflict (schedule_id, due_at) do nothing;

  get diagnostics inserted_count = row_count;
  return inserted_count;
end;
$$;

revoke execute on function public.mark_missed_dose_events()
  from public, anon, authenticated;

create extension if not exists pg_cron with schema pg_catalog;

select cron.schedule(
  'medicine-buddy-mark-missed-doses',
  '* * * * *',
  'select public.mark_missed_dose_events();'
);
