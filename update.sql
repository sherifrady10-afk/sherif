-- شغّل الملف ده مرة واحدة في Supabase > SQL Editor قبل رفع النسخة الجديدة
alter table doctors
  add column if not exists map_url text,
  add column if not exists lat double precision,
  add column if not exists lng double precision,
  add column if not exists booking_closed boolean not null default false,
  add column if not exists max_daily int not null default 0;

-- رقم الحجز + كام واحد قدامك (المريض صاحب الحجز بس يقدر يسأل)
drop function if exists queue_info(uuid);
create or replace function queue_info(appt text)
returns table(pos int, ahead int) language sql stable security definer set search_path=public as $$
  select (count(*) filter (where b.slot < a.slot))::int + 1,
         (count(*) filter (where b.slot < a.slot))::int
  from appointments a
  join appointments b on b.doctor_id=a.doctor_id and b.day=a.day and b.status in ('pending','confirmed')
  where a.id::text=appt and a.patient_id=auth.uid()
  group by a.id
$$;
grant execute on function queue_info(text) to authenticated;

-- منع الحجز لو الدكتور قافل الحجز أو العدد اكتمل (حماية من السيرفر)
create or replace function chk_booking() returns trigger language plpgsql security definer set search_path=public as $$
declare d doctors%rowtype; n int;
begin
  select * into d from doctors where id=new.doctor_id;
  if d.booking_closed then raise exception 'booking closed'; end if;
  if coalesce(d.max_daily,0)>0 then
    select count(*) into n from appointments where doctor_id=new.doctor_id and day=new.day and status<>'cancelled';
    if n>=d.max_daily then raise exception 'day full'; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_chk_booking on appointments;
create trigger trg_chk_booking before insert on appointments for each row execute function chk_booking();
