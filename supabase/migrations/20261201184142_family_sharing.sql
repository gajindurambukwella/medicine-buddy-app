-- Owner-controlled, one-use invitations for up to four additional caregivers
-- per elder. Invite codes are hashed and never exposed by table access.
create table if not exists public.family_members (
  id uuid primary key default gen_random_uuid(),
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  member_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (elder_id, member_id),
  check (owner_id <> member_id)
);

create index if not exists family_members_member_elder_idx
  on public.family_members(member_id, elder_id);

-- Serialize joins on the elder row so simultaneous invite redemptions cannot
-- exceed four invitees (the elder owner plus four family members).
create or replace function public.enforce_family_member_limit()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  profile_owner uuid;
  member_count integer;
begin
  select e.owner_id into profile_owner
  from public.elder_profiles e
  where e.id = new.elder_id
  for update;

  if profile_owner is null or profile_owner <> new.owner_id then
    raise exception 'Family membership does not match the elder owner'
      using errcode = '23514';
  end if;

  select count(*) into member_count
  from public.family_members f
  where f.elder_id = new.elder_id;

  if member_count >= 4 then
    raise exception 'This elder already has four family members'
      using errcode = '23514';
  end if;

  return new;
end;
$$;

revoke execute on function public.enforce_family_member_limit()
  from public, anon, authenticated;
drop trigger if exists family_members_enforce_limit on public.family_members;
create trigger family_members_enforce_limit
  before insert on public.family_members
  for each row execute function public.enforce_family_member_limit();

alter table public.family_members enable row level security;
revoke all on public.family_members from public, anon, authenticated;
grant select on public.family_members to authenticated;
grant select, insert, update, delete on public.family_members to service_role;
drop policy if exists family_members_read on public.family_members;
create policy family_members_read on public.family_members
  for select to authenticated using (
    member_id = (select auth.uid()) or owner_id = (select auth.uid())
  );

create table if not exists public.family_invites (
  id uuid primary key default gen_random_uuid(),
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  code_hash text not null unique check (code_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_by uuid references auth.users(id) on delete set null,
  used_at timestamptz,
  check (expires_at > created_at),
  check ((used_by is null) = (used_at is null))
);

create index if not exists family_invites_elder_recent_idx
  on public.family_invites(elder_id, created_at desc);

alter table public.family_invites enable row level security;
revoke all on public.family_invites from public, anon, authenticated;
grant select, insert, update, delete on public.family_invites to service_role;

-- Extend elder profile visibility to invited caregivers.
drop policy if exists elder_profiles_read on public.elder_profiles;
create policy elder_profiles_read on public.elder_profiles
  for select to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = elder_profiles.id
        and d.auth_user_id = (select auth.uid())
    ) or exists (
      select 1 from public.family_members f
      where f.elder_id = elder_profiles.id
        and f.member_id = (select auth.uid())
    )
  );

-- Shared caregivers can read and manage medicines for elders who invited them.
drop policy if exists medicines_read on public.medicines;
create policy medicines_read on public.medicines
  for select to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = medicines.elder_id
        and d.auth_user_id = (select auth.uid())
    ) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicines.elder_id
        and f.member_id = (select auth.uid())
    )
  );

drop policy if exists medicines_insert on public.medicines;
create policy medicines_insert on public.medicines
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and (
      exists (
        select 1 from public.elder_profiles e
        where e.id = medicines.elder_id
          and e.owner_id = (select auth.uid())
      ) or exists (
        select 1 from public.family_members f
        where f.elder_id = medicines.elder_id
          and f.member_id = (select auth.uid())
      )
    )
  );

drop policy if exists medicines_update on public.medicines;
create policy medicines_update on public.medicines
  for update to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicines.elder_id
        and f.member_id = (select auth.uid())
    )
  ) with check (
    (owner_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicines.elder_id
        and f.member_id = (select auth.uid())
    )) and (
      exists (
        select 1 from public.elder_profiles e
        where e.id = medicines.elder_id
          and e.owner_id = (select auth.uid())
      ) or exists (
        select 1 from public.family_members f
        where f.elder_id = medicines.elder_id
          and f.member_id = (select auth.uid())
      )
    )
  );

drop policy if exists medicines_delete on public.medicines;
create policy medicines_delete on public.medicines
  for delete to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicines.elder_id
        and f.member_id = (select auth.uid())
    )
  );

drop policy if exists schedules_read on public.medicine_schedules;
create policy schedules_read on public.medicine_schedules
  for select to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = medicine_schedules.elder_id
        and d.auth_user_id = (select auth.uid())
    ) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicine_schedules.elder_id
        and f.member_id = (select auth.uid())
    )
  );

drop policy if exists schedules_insert on public.medicine_schedules;
create policy schedules_insert on public.medicine_schedules
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.medicines m
      where m.id = medicine_schedules.medicine_id
        and m.elder_id = medicine_schedules.elder_id
        and (
          m.owner_id = (select auth.uid()) or exists (
            select 1 from public.family_members f
            where f.elder_id = medicine_schedules.elder_id
              and f.member_id = (select auth.uid())
          )
        )
    ) and (
      exists (
        select 1 from public.elder_profiles e
        where e.id = medicine_schedules.elder_id
          and e.owner_id = (select auth.uid())
      ) or exists (
        select 1 from public.family_members f
        where f.elder_id = medicine_schedules.elder_id
          and f.member_id = (select auth.uid())
      )
    )
  );

drop policy if exists schedules_update on public.medicine_schedules;
create policy schedules_update on public.medicine_schedules
  for update to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicine_schedules.elder_id
        and f.member_id = (select auth.uid())
    )
  ) with check (
    (owner_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicine_schedules.elder_id
        and f.member_id = (select auth.uid())
    )) and (
      exists (
        select 1 from public.elder_profiles e
        where e.id = medicine_schedules.elder_id
          and e.owner_id = (select auth.uid())
      ) or exists (
        select 1 from public.family_members f
        where f.elder_id = medicine_schedules.elder_id
          and f.member_id = (select auth.uid())
      )
    )
  );

drop policy if exists schedules_delete on public.medicine_schedules;
create policy schedules_delete on public.medicine_schedules
  for delete to authenticated using (
    owner_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = medicine_schedules.elder_id
        and f.member_id = (select auth.uid())
    )
  );

drop policy if exists dose_events_read on public.dose_events;
create policy dose_events_read on public.dose_events
  for select to authenticated using (
    exists (
      select 1 from public.elder_profiles e
      where e.id = dose_events.elder_id
        and e.owner_id = (select auth.uid())
    ) or exists (
      select 1 from public.elder_devices d
      where d.elder_id = dose_events.elder_id
        and d.auth_user_id = (select auth.uid())
    ) or exists (
      select 1 from public.family_members f
      where f.elder_id = dose_events.elder_id
        and f.member_id = (select auth.uid())
    )
  );

drop policy if exists pairing_requests_read on public.pairing_requests;
create policy pairing_requests_read on public.pairing_requests
  for select to authenticated using (
    family_id = (select auth.uid()) or exists (
      select 1 from public.family_members f
      where f.elder_id = pairing_requests.elder_id
        and f.member_id = (select auth.uid())
    )
  );

-- Family members need live updates when a caregiver joins or is removed.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'family_members'
    ) then
    alter publication supabase_realtime add table public.family_members;
  end if;
end $$;
