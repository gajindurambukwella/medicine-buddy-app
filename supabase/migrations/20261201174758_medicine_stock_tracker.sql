-- Optional shared inventory. Quantities and units are entered by the family
-- from the current label; the app never derives a dose from these values.
alter table public.medicines
  add column if not exists stock_remaining numeric(10,2),
  add column if not exists units_per_dose numeric(10,2),
  add column if not exists stock_unit text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'medicines_stock_remaining_nonnegative'
      and conrelid = 'public.medicines'::regclass
  ) then
    alter table public.medicines
      add constraint medicines_stock_remaining_nonnegative
      check (stock_remaining is null or stock_remaining >= 0);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'medicines_units_per_dose_positive'
      and conrelid = 'public.medicines'::regclass
  ) then
    alter table public.medicines
      add constraint medicines_units_per_dose_positive
      check (units_per_dose is null or units_per_dose > 0);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'medicines_stock_fields_together'
      and conrelid = 'public.medicines'::regclass
  ) then
    alter table public.medicines
      add constraint medicines_stock_fields_together
      check (
        (stock_remaining is null and units_per_dose is null and stock_unit is null)
        or (
          stock_remaining is not null
          and units_per_dose is not null
          and stock_unit is not null
          and length(trim(stock_unit)) between 1 and 24
        )
      );
  end if;
end $$;

-- Paired elder phones may change only the remaining count. The existing
-- family-owner policy also allows caregivers to set/refill that same column.
revoke update on public.medicines from authenticated;
grant update (stock_remaining) on public.medicines to authenticated;

drop policy if exists medicines_stock_update on public.medicines;
create policy medicines_stock_update on public.medicines
  for update to authenticated
  using (exists (
    select 1 from public.elder_devices d
    where d.elder_id = medicines.elder_id
      and d.auth_user_id = (select auth.uid())
  ))
  with check (exists (
    select 1 from public.elder_devices d
    where d.elder_id = medicines.elder_id
      and d.auth_user_id = (select auth.uid())
  ));

-- A dose-event upsert is idempotent by (schedule_id, due_at). Decrement only
-- on the first transition to Taken, in the same transaction as the event.
create or replace function public.decrease_stock_on_taken_response()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if old.status = 'taken' and new.status <> 'taken' then
      raise exception 'A taken dose response cannot be changed';
    end if;
    if old.status = 'taken' or new.status <> 'taken' then
      return new;
    end if;
  elsif new.status <> 'taken' then
    return new;
  end if;

  update public.medicines m
  set stock_remaining = greatest(m.stock_remaining - m.units_per_dose, 0)
  where m.id = new.medicine_id
    and m.elder_id = new.elder_id
    and m.stock_remaining is not null;

  return new;
end;
$$;

revoke execute on function public.decrease_stock_on_taken_response()
  from public, anon, authenticated;

drop trigger if exists dose_events_decrease_stock_on_taken
  on public.dose_events;
create trigger dose_events_decrease_stock_on_taken
  before insert or update of status on public.dose_events
  for each row execute function public.decrease_stock_on_taken_response();
