-- Add the Firebase service account through the Supabase Vault dashboard using
-- the name medicine_buddy_fcm_service_account. Keep its JSON out of SQL files.
create or replace function public.family_push_is_configured()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from vault.secrets
    where name = 'medicine_buddy_fcm_service_account'
  );
$function$;

create or replace function public.get_family_push_service_account()
returns text
language sql
stable
security definer
set search_path = ''
as $function$
  select decrypted_secret
  from vault.decrypted_secrets
  where name = 'medicine_buddy_fcm_service_account'
  limit 1;
$function$;

revoke all on function public.family_push_is_configured() from public, anon, authenticated;
revoke all on function public.get_family_push_service_account() from public, anon, authenticated;
grant execute on function public.family_push_is_configured() to service_role;
grant execute on function public.get_family_push_service_account() to service_role;

-- This job stays idle until the private Firebase service-account secret exists.
-- The custom dispatch secret is held in Vault and checked again by the function.
select cron.unschedule(jobid)
from cron.job
where jobname = 'medicine-buddy-dispatch-family-push';

select cron.schedule(
  'medicine-buddy-dispatch-family-push',
  '* * * * *',
  $job$
    select net.http_post(
      url := 'https://rvyyafgpagkpnyundfsi.supabase.co/functions/v1/family-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', 'sb_publishable_gZydx2wy-K8OUb-7mJTr5w_A8SMbmWR',
        'x-medicine-buddy-dispatch-secret', (
          select decrypted_secret
          from vault.decrypted_secrets
          where name = 'medicine_buddy_push_dispatch_secret'
          limit 1
        )
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 10000
    )
    where public.family_push_is_configured()
      and exists (
        select 1 from vault.decrypted_secrets
        where name = 'medicine_buddy_push_dispatch_secret'
      );
  $job$
);
