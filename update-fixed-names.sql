-- Names are fixed per account: only admins can set or change them.
do $$ begin
  if (select count(*) from auth.users) <> 1 then
    raise exception 'Expected exactly one account (Cole''s) before making it admin';
  end if;
end $$;

drop policy if exists "users can update their own profile" on public.profiles;
create policy "admins can set account names" on public.profiles
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
-- column grant stays display_name only, so even admins can't flip the admin flag from the site

create unique index if not exists profiles_unique_name on public.profiles (lower(display_name)) where display_name <> '';

-- Admin-only list of accounts (with email) for the site's Manage accounts panel.
create or replace function public.list_accounts()
returns table (id uuid, email text, display_name text, is_admin boolean)
language sql stable security definer set search_path = public as $$
  select p.id, u.email::text, p.display_name, p.is_admin
  from public.profiles p join auth.users u on u.id = p.id
  where public.is_admin()
  order by u.email
$$;
revoke execute on function public.list_accounts() from anon;

-- Make sure the existing account has a profile, then make it the admin.
insert into public.profiles (id) select id from auth.users on conflict (id) do nothing;
update public.profiles set is_admin = true;

select u.email, p.display_name, p.is_admin from public.profiles p join auth.users u on u.id = p.id;
