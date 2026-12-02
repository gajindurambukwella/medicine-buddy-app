-- pg_net will invoke the server-side dispatcher from pg_cron after Firebase
-- credentials are configured. Its objects live outside the exposed API schema.
create extension if not exists pg_net with schema extensions;

do $migration$
begin
  if not exists (
    select 1
    from vault.secrets
    where name = 'medicine_buddy_push_dispatch_secret'
  ) then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'medicine_buddy_push_dispatch_secret',
      'Authorizes the scheduled Medicine Buddy family-push dispatcher.'
    );
  end if;
end;
$migration$;

-- The dispatcher service can verify the Vault-held key without ever reading
-- or returning its plaintext value.
create or replace function public.is_family_push_dispatch_secret(p_candidate text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce(
    p_candidate is not null
    and p_candidate <> ''
    and exists (
      select 1
      from vault.decrypted_secrets
      where name = 'medicine_buddy_push_dispatch_secret'
        and decrypted_secret = p_candidate
    ),
    false
  );
$function$;

revoke all on function public.is_family_push_dispatch_secret(text)
  from public, anon, authenticated;
grant execute on function public.is_family_push_dispatch_secret(text)
  to service_role;
