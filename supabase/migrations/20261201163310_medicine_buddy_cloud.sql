-- Medicine Buddy shared family / elder data. All client access is scoped by RLS.
create table if not exists public.elder_profiles (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null check (length(trim(display_name)) between 1 and 80),
  elder_code text not null unique check (elder_code ~ '^[A-HJ-NP-Z2-9]{12}$'),
  timezone text not null default 'Asia/Colombo',
  created_at timestamptz not null default now()
);

create table if not exists public.elder_devices (
  auth_user_id uuid primary key references auth.users(id) on delete cascade,
  family_id uuid not null references auth.users(id) on delete cascade,
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (auth_user_id, elder_id)
);

create table if not exists public.medicines (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 120),
  dose_label text not null check (length(trim(dose_label)) between 1 and 100),
  instructions text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (id, elder_id)
);

create table if not exists public.medicine_schedules (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  medicine_id uuid not null,
  time_local time not null,
  days_of_week smallint[] not null check (
    cardinality(days_of_week) between 1 and 7 and
    days_of_week <@ array[1,2,3,4,5,6,7]::smallint[]
  ),
  start_date date not null default current_date,
  end_date date,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint schedule_medicine_belongs_to_elder
    foreign key (medicine_id, elder_id)
    references public.medicines(id, elder_id) on delete cascade,
  unique (id, elder_id, medicine_id),
  check (end_date is null or end_date >= start_date)
);

create table if not exists public.dose_events (
  id uuid primary key default gen_random_uuid(),
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  medicine_id uuid not null,
  schedule_id uuid not null,
  due_at timestamptz not null,
  status text not null check (status in ('taken', 'not_taken')),
  responded_at timestamptz not null default now(),
  constraint dose_medicine_belongs_to_elder
    foreign key (medicine_id, elder_id)
    references public.medicines(id, elder_id) on delete cascade,
  constraint dose_schedule_belongs_to_elder_and_medicine
    foreign key (schedule_id, elder_id, medicine_id)
    references public.medicine_schedules(id, elder_id, medicine_id) on delete cascade,
  unique (schedule_id, due_at)
);

create table if not exists public.pairing_requests (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references auth.users(id) on delete cascade,
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  device_user_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'paired', 'expired')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  approved_at timestamptz,
  paired_at timestamptz
);

create table if not exists public.pairing_secrets (
  request_id uuid primary key references public.pairing_requests(id) on delete cascade,
  code_hash text not null,
  attempts integer not null default 0 check (attempts >= 0),
  valid_until timestamptz not null
);
alter table public.pairing_secrets enable row level security;
revoke all on public.pairing_secrets from public, anon, authenticated;
grant select, insert, update, delete on public.pairing_secrets to service_role;

create index if not exists medicines_elder_active_idx
  on public.medicines(elder_id, is_active);
create index if not exists schedules_elder_active_idx
  on public.medicine_schedules(elder_id, is_active, time_local);
create index if not exists dose_events_elder_due_idx
  on public.dose_events(elder_id, due_at desc);
create index if not exists pairing_requests_family_recent_idx
  on public.pairing_requests(family_id, created_at desc);

alter table public.elder_profiles enable row level security;
alter table public.elder_devices enable row level security;
alter table public.medicines enable row level security;
alter table public.medicine_schedules enable row level security;
alter table public.dose_events enable row level security;
alter table public.pairing_requests enable row level security;

revoke all on public.elder_profiles, public.elder_devices, public.medicines,
  public.medicine_schedules, public.dose_events, public.pairing_requests
  from anon, authenticated;
grant select, insert, update, delete on public.elder_profiles to authenticated;
grant select on public.elder_devices to authenticated;
grant select, insert, update, delete on public.medicines,
  public.medicine_schedules to authenticated;
grant select, insert, update on public.dose_events to authenticated;
grant select on public.pairing_requests to authenticated;

create policy elder_profiles_read on public.elder_profiles
  for select to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = elder_profiles.id and d.auth_user_id = (select auth.uid())
    )
  );
create policy elder_profiles_insert on public.elder_profiles
  for insert to authenticated with check (owner_id = (select auth.uid()));
create policy elder_profiles_update on public.elder_profiles
  for update to authenticated using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
create policy elder_profiles_delete on public.elder_profiles
  for delete to authenticated using (owner_id = (select auth.uid()));

create policy elder_devices_read on public.elder_devices
  for select to authenticated using (
    auth_user_id = (select auth.uid()) or family_id = (select auth.uid())
  );

create policy medicines_read on public.medicines
  for select to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = medicines.elder_id and d.auth_user_id = (select auth.uid())
    )
  );
create policy medicines_insert on public.medicines
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.elder_profiles e
      where e.id = medicines.elder_id and e.owner_id = (select auth.uid())
    )
  );
create policy medicines_update on public.medicines
  for update to authenticated using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()) and exists (
    select 1 from public.elder_profiles e
    where e.id = medicines.elder_id and e.owner_id = (select auth.uid())
  ));
create policy medicines_delete on public.medicines
  for delete to authenticated using (owner_id = (select auth.uid()));

create policy schedules_read on public.medicine_schedules
  for select to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = medicine_schedules.elder_id and d.auth_user_id = (select auth.uid())
    )
  );
create policy schedules_insert on public.medicine_schedules
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.elder_profiles e
      where e.id = medicine_schedules.elder_id and e.owner_id = (select auth.uid())
    ) and exists (
      select 1 from public.medicines m
      where m.id = medicine_schedules.medicine_id
        and m.elder_id = medicine_schedules.elder_id
        and m.owner_id = (select auth.uid())
    )
  );
create policy schedules_update on public.medicine_schedules
  for update to authenticated using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()) and exists (
    select 1 from public.elder_profiles e
    where e.id = medicine_schedules.elder_id and e.owner_id = (select auth.uid())
  ));
create policy schedules_delete on public.medicine_schedules
  for delete to authenticated using (owner_id = (select auth.uid()));

create policy dose_events_read on public.dose_events
  for select to authenticated using (
    exists (select 1 from public.elder_profiles e
      where e.id = dose_events.elder_id and e.owner_id = (select auth.uid()))
    or exists (select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id and d.auth_user_id = (select auth.uid()))
  );
create policy dose_events_insert on public.dose_events
  for insert to authenticated with check (
    exists (select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id and d.auth_user_id = (select auth.uid()))
  );
create policy dose_events_update on public.dose_events
  for update to authenticated using (
    exists (select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id and d.auth_user_id = (select auth.uid()))
  ) with check (
    exists (select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id and d.auth_user_id = (select auth.uid()))
  );

create policy pairing_requests_read on public.pairing_requests
  for select to authenticated using (family_id = (select auth.uid()));

-- Enable the tables used by live family dashboards and device updates.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='elder_profiles') then alter publication supabase_realtime add table public.elder_profiles; end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='elder_devices') then alter publication supabase_realtime add table public.elder_devices; end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='medicines') then alter publication supabase_realtime add table public.medicines; end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='medicine_schedules') then alter publication supabase_realtime add table public.medicine_schedules; end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='dose_events') then alter publication supabase_realtime add table public.dose_events; end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='pairing_requests') then alter publication supabase_realtime add table public.pairing_requests; end if;
  end if;
end $$;
