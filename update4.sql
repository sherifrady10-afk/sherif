-- شغّله مرة واحدة في SQL Editor. آمن لو اتشغّل أكتر من مرة.

-- 1) التأكد من وجود كل الأعمدة المطلوبة (لو أي ملف قبل كده ما اتشغّلش كامل)
alter table doctors
  add column if not exists map_url text,
  add column if not exists lat double precision,
  add column if not exists lng double precision,
  add column if not exists booking_closed boolean not null default false,
  add column if not exists max_daily int not null default 0;
alter table appointments add column if not exists ticket_no int;

-- 2) جدول حماية الدخول من التخمين
create table if not exists reset_codes(
  phone text primary key, code_hash text not null default '-', expires_at timestamptz not null default now(),
  tries int not null default 0, created_at timestamptz not null default now());
alter table reset_codes enable row level security;

-- 3) منع الحجز لو مقفول / اكتمل العدد / نفس المريض حاجز عند نفس الدكتور في نفس اليوم
create or replace function chk_booking() returns trigger language plpgsql security definer set search_path=public as $$
declare d doctors%rowtype; n int;
begin
  select * into d from doctors where id=new.doctor_id;
  if d.booking_closed then raise exception 'booking closed'; end if;
  if exists(select 1 from appointments where doctor_id=new.doctor_id and patient_id=new.patient_id and day=new.day and status in ('pending','confirmed')) then
    raise exception 'duplicate booking';
  end if;
  if coalesce(d.max_daily,0)>0 then
    select count(*) into n from appointments where doctor_id=new.doctor_id and day=new.day and status<>'cancelled';
    if n>=d.max_daily then raise exception 'day full'; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_chk_booking on appointments;
create trigger trg_chk_booking before insert on appointments for each row execute function chk_booking();
