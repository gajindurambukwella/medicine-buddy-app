-- Create a missed-dose event after the five-minute reminder response window.
-- The existing one-minute Cron job will dispatch the family notification.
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
  where due_at <= now() - interval '5 minutes'
    and due_at > now() - interval '8 days'
  on conflict (schedule_id, due_at) do nothing;

  get diagnostics inserted_count = row_count;
  return inserted_count;
end;
$$;
