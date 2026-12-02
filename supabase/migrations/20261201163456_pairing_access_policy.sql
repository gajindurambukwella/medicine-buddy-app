-- Keep pairing secret rows inaccessible to app roles and index relation lookups.
create policy pairing_secrets_block_clients on public.pairing_secrets
  for all to anon, authenticated using (false) with check (false);

create index if not exists elder_profiles_owner_id_idx
  on public.elder_profiles(owner_id);
create index if not exists elder_devices_elder_id_idx
  on public.elder_devices(elder_id);
create index if not exists elder_devices_family_id_idx
  on public.elder_devices(family_id);
create index if not exists medicines_owner_id_idx
  on public.medicines(owner_id);
create index if not exists medicine_schedules_owner_id_idx
  on public.medicine_schedules(owner_id);
create index if not exists medicine_schedules_medicine_elder_idx
  on public.medicine_schedules(medicine_id, elder_id);
create index if not exists dose_events_medicine_elder_idx
  on public.dose_events(medicine_id, elder_id);
create index if not exists dose_events_schedule_elder_medicine_idx
  on public.dose_events(schedule_id, elder_id, medicine_id);
create index if not exists pairing_requests_device_user_id_idx
  on public.pairing_requests(device_user_id);
create index if not exists pairing_requests_elder_id_idx
  on public.pairing_requests(elder_id);
