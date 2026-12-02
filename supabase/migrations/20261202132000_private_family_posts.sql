create table if not exists public.family_posts (
  id uuid primary key default gen_random_uuid(),
  elder_id uuid not null references public.elder_profiles(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (
    length(trim(body)) between 1 and 500
  ),
  created_at timestamptz not null default now()
);

create index if not exists family_posts_elder_created_idx
  on public.family_posts(elder_id, created_at desc);

alter table public.family_posts enable row level security;
revoke all on public.family_posts from public, anon, authenticated;
grant select, insert, delete on public.family_posts to authenticated;
grant select, insert, update, delete on public.family_posts to service_role;

create policy family_posts_read on public.family_posts
  for select to authenticated using (
    exists (
      select 1 from public.elder_profiles e
      where e.id = family_posts.elder_id
        and (
          e.owner_id = (select auth.uid())
          or exists (
            select 1 from public.family_members f
            where f.elder_id = e.id
              and f.member_id = (select auth.uid())
          )
          or exists (
            select 1 from public.elder_devices d
            where d.elder_id = e.id
              and d.auth_user_id = (select auth.uid())
          )
        )
    )
  );

create policy family_posts_insert on public.family_posts
  for insert to authenticated with check (
    author_id = (select auth.uid())
    and (select auth.jwt() ->> 'is_anonymous') is distinct from 'true'
    and exists (
      select 1 from public.elder_profiles e
      where e.id = family_posts.elder_id
        and (
          e.owner_id = (select auth.uid())
          or exists (
            select 1 from public.family_members f
            where f.elder_id = e.id
              and f.member_id = (select auth.uid())
          )
        )
    )
  );

create policy family_posts_delete_own on public.family_posts
  for delete to authenticated using (
    author_id = (select auth.uid())
    and exists (
      select 1 from public.elder_profiles e
      where e.id = family_posts.elder_id
        and (
          e.owner_id = (select auth.uid())
          or exists (
            select 1 from public.family_members f
            where f.elder_id = e.id
              and f.member_id = (select auth.uid())
          )
        )
    )
  );
