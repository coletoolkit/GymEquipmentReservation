-- Reservation windows (clinic time): morning slots 8:30 AM to 12:00 PM, afternoon slots 12:00 PM to 4:00 PM.
-- Outside its window a slot can't be reserved or cancelled by anyone, admins included.
create or replace function public.slot_open(k text) returns boolean
language sql stable as $$
  select case when k < '1200' then t >= time '08:30' and t < time '12:00'
              else t >= time '12:00' and t < time '16:00' end
  from (select (now() at time zone 'America/New_York')::time as t) x
$$;

drop policy "users reserve for themselves, today only" on public.reservations;
create policy "users reserve for themselves, today only, while the section is open" on public.reservations
  for insert to authenticated
  with check (user_id = auth.uid() and day = public.clinic_today() and public.slot_open(slot_key));

drop policy "users cancel their own, admins cancel any" on public.reservations;
create policy "users cancel their own, admins cancel any, while the section is open" on public.reservations
  for delete to authenticated
  using ((user_id = auth.uid() or public.is_admin()) and public.slot_open(slot_key));

select public.slot_open('0900') as morning_open_now, public.slot_open('1300') as afternoon_open_now,
       (now() at time zone 'America/New_York')::time as clinic_time;
