-- شغّل الملف ده مرة واحدة في Supabase > SQL Editor

-- 1) أعمدة العيادة (لو موجودة قبل كده مفيش مشكلة)
alter table public.doctors
  add column if not exists booking_closed boolean not null default false,
  add column if not exists max_daily int not null default 0,
  add column if not exists map_url text,
  add column if not exists lat double precision,
  add column if not exists lng double precision;

-- 2) السماح للدكتور بتعديل صفه هو بس (من غير ما يغيّر الحالة أو التقييم)
--    ده اللي بيصلّح "التعديل مش بيحفظ" و"قفل الحجز مش بيشتغل" لو السبب صلاحيات.
alter table public.doctors enable row level security;
drop policy if exists doctor_update_own_v5 on public.doctors;
create policy doctor_update_own_v5 on public.doctors
  for update to authenticated
  using (auth.uid() = id)
  with check (
    auth.uid() = id
    and status = (select d.status from public.doctors d where d.id = doctors.id)
    and rating_sum = (select d.rating_sum from public.doctors d where d.id = doctors.id)
    and rating_count = (select d.rating_count from public.doctors d where d.id = doctors.id)
  );

-- 3) سجل فترات الحجز للتقارير
create table if not exists public.doctor_periods (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.doctors(id) on delete cascade,
  reason text not null default 'manual',   -- manual = قفل الحجز | full = اكتمال العدد
  appt_ids uuid[] not null default '{}',
  from_day date,
  to_day date,
  price numeric not null default 0,
  closed_at timestamptz not null default now()
);
alter table public.doctor_periods enable row level security;
drop policy if exists periods_select_own on public.doctor_periods;
drop policy if exists periods_insert_own on public.doctor_periods;
create policy periods_select_own on public.doctor_periods for select to authenticated using (doctor_id = auth.uid());
create policy periods_insert_own on public.doctor_periods for insert to authenticated with check (doctor_id = auth.uid());

notify pgrst, 'reload schema';
