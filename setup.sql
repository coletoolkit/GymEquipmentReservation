-- Database setup for the PT Gym Equipment Reservations site.
-- Run once in the Supabase SQL editor.

-- ---------- helpers ----------
create or replace function public.clinic_today() returns date
language sql stable as $$ select (now() at time zone 'America/New_York')::date $$;

-- ---------- profiles (display name and admin flag for each login) ----------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  is_admin boolean not null default false
);
alter table public.profiles enable row level security;
create policy "signed in users can read profiles" on public.profiles
  for select to authenticated using (true);
create policy "users can update their own profile" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
grant select on public.profiles to authenticated;
grant update (display_name) on public.profiles to authenticated;   -- users can change their name, never the admin flag

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'display_name', ''));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from public.profiles where id = auth.uid()), false)
$$;

-- ---------- reservations ----------
create table public.reservations (
  id bigint generated always as identity primary key,
  day date not null default public.clinic_today(),
  slot_key text not null,
  equip_id text not null,
  label text not null default '',
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null default '',
  created_at timestamptz not null default now(),
  unique (day, slot_key, equip_id)            -- one person per box
);
alter table public.reservations enable row level security;
create policy "signed in users can read reservations" on public.reservations
  for select to authenticated using (true);
create policy "users reserve for themselves, today only" on public.reservations
  for insert to authenticated with check (user_id = auth.uid() and day = public.clinic_today());
create policy "users cancel their own, admins cancel any" on public.reservations
  for delete to authenticated using (user_id = auth.uid() or public.is_admin());
grant select, insert, delete on public.reservations to authenticated;

-- The server fills in who and when, so nobody can reserve under someone else's name.
create or replace function public.set_reservation_owner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  new.day := public.clinic_today();
  select display_name into new.name from public.profiles where id = auth.uid();
  if new.name is null or new.name = '' then
    raise exception 'Please set your name before reserving';
  end if;
  return new;
end $$;
create trigger reservations_set_owner before insert on public.reservations
  for each row execute function public.set_reservation_owner();

-- ---------- activity log ----------
create table public.activity_log (
  id bigint generated always as identity primary key,
  day date not null default public.clinic_today(),
  at timestamptz not null default now(),
  actor text not null,
  action text not null,
  owner text not null,
  label text not null
);
alter table public.activity_log enable row level security;
create policy "signed in users can read the log" on public.activity_log
  for select to authenticated using (true);
grant select on public.activity_log to authenticated;      -- only the trigger below writes to it

create or replace function public.log_reservation() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor_name text;
begin
  select display_name into actor_name from public.profiles where id = auth.uid();
  if tg_op = 'INSERT' then
    insert into public.activity_log (day, actor, action, owner, label)
    values (new.day, coalesce(actor_name, new.name), 'reserved', new.name, new.label);
    return new;
  end if;
  if auth.uid() is null then return old; end if;            -- nightly cleanup is not logged
  insert into public.activity_log (day, actor, action, owner, label)
  values (old.day, coalesce(actor_name, 'Someone'), 'cancelled', old.name, old.label);
  return old;
end $$;
create trigger reservations_log after insert or delete on public.reservations
  for each row execute function public.log_reservation();

-- ---------- live updates ----------
alter publication supabase_realtime add table public.reservations, public.activity_log;

-- ---------- nightly cleanup (the page already shows only today's date) ----------
create extension if not exists pg_cron;
select cron.schedule(
  'clear-old-reservations',
  '15 6 * * *',
  $$ delete from public.reservations where day < public.clinic_today();
     delete from public.activity_log where day < public.clinic_today(); $$
);
