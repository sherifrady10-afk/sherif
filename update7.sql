-- شغّل الملف ده في Supabase > SQL Editor (بعد update5 و update6)

-- 1) فترات إغلاق العيادة (من يوم لحد يوم، صباحي / مسائي / الاتنين) والمرضى بيشوفوها
create table if not exists public.doctor_closures (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.doctors(id) on delete cascade,
  from_day date not null,
  to_day date not null,
  shift text not null default 'both' check (shift in ('both','am','pm')),
  note text,
  created_at timestamptz not null default now(),
  check (to_day >= from_day)
);
alter table public.doctor_closures enable row level security;
drop policy if exists closures_read on public.doctor_closures;
drop policy if exists closures_ins on public.doctor_closures;
drop policy if exists closures_del on public.doctor_closures;
create policy closures_read on public.doctor_closures for select to anon, authenticated using (true);
create policy closures_ins  on public.doctor_closures for insert to authenticated with check (doctor_id = auth.uid());
create policy closures_del  on public.doctor_closures for delete to authenticated using (doctor_id = auth.uid());

-- 2) حذف التذاكر المنتهية: بيتشالوا من قايمة صاحبهم بس، والطرف التاني والتقارير مبيتأثروش
alter table public.appointments
  add column if not exists hidden_by_patient boolean not null default false,
  add column if not exists hidden_by_doctor  boolean not null default false;

create or replace function public.hide_appointment(appt uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r record;
begin
  select patient_id, doctor_id, status::text as st into r from public.appointments where id = appt;
  if not found then raise exception 'التذكرة مش موجودة'; end if;
  if r.st not in ('done','cancelled','noshow') then raise exception 'التذكرة لسه شغالة ومينفعش تتحذف'; end if;
  if r.patient_id = auth.uid() then
    update public.appointments set hidden_by_patient = true where id = appt;
  elsif r.doctor_id = auth.uid() then
    update public.appointments set hidden_by_doctor = true where id = appt;
  else
    raise exception 'مش مسموح';
  end if;
end $$;

create or replace function public.hide_finished()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.appointments set hidden_by_patient = true
    where patient_id = auth.uid() and status::text in ('done','cancelled','noshow');
  update public.appointments set hidden_by_doctor = true
    where doctor_id = auth.uid() and status::text in ('done','cancelled','noshow');
end $$;

revoke all on function public.hide_appointment(uuid) from public;
revoke all on function public.hide_finished() from public;
grant execute on function public.hide_appointment(uuid) to authenticated;
grant execute on function public.hide_finished() to authenticated;

notify pgrst, 'reload schema';
