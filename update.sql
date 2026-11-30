-- شغّل الملف ده في SQL Editor (مرة واحدة). مش بيمسح اشتراكات الإشعارات.
-- 1) رقم كشف ثابت لكل حجز (بيتحدد وقت الحجز ومبيتغيرش)
alter table appointments add column if not exists ticket_no int;
create or replace function set_ticket() returns trigger language plpgsql security definer set search_path=public as $$
begin
  perform pg_advisory_xact_lock(hashtext(new.doctor_id::text||new.day::text));
  select coalesce(max(ticket_no),0)+1 into new.ticket_no from appointments where doctor_id=new.doctor_id and day=new.day;
  return new;
end $$;
drop trigger if exists trg_ticket on appointments;
create trigger trg_ticket before insert on appointments for each row execute function set_ticket();
update appointments a set ticket_no=r.n from (select id,row_number() over (partition by doctor_id,day order by slot) n from appointments) r where a.id=r.id and a.ticket_no is null;

-- 2) رقم الكشف الثابت + عدد الكشوفات المتبقية قبلك
create or replace function queue_info(appt text)
returns table(pos int, ahead int) language sql stable security definer set search_path=public as $$
  select coalesce(a.ticket_no,0)::int,
         (select count(*) from appointments b where b.doctor_id=a.doctor_id and b.day=a.day and b.status in ('pending','confirmed') and b.slot<a.slot)::int
  from appointments a where a.id::text=appt and a.patient_id=auth.uid()
$$;

-- 3) إشعار الدور بالرقم الثابت
create or replace function appt_push() returns trigger language plpgsql security definer set search_path=public,extensions as $$
declare r record; who uuid:=auth.uid(); pn text; tm text:=to_char(new.slot,'HH24:MI');
begin
  select full_name into pn from profiles where id=new.patient_id;
  if tg_op='INSERT' then
    perform push_to(new.doctor_id,'حجز جديد 🆕',coalesce(pn,'مريض')||' · '||new.day||' '||tm);
  elsif new.status is distinct from old.status then
    if new.status='confirmed' then perform push_to(new.patient_id,'تم تأكيد حجزك ✅',new.day||' '||tm);
    elsif new.status='cancelled' then
      if who=new.patient_id then perform push_to(new.doctor_id,'تم إلغاء حجز ❌',coalesce(pn,'مريض')||' · '||new.day||' '||tm);
      else perform push_to(new.patient_id,'تم إلغاء حجزك ❌',new.day||' '||tm); end if;
    end if;
    if new.status in ('done','noshow','cancelled') and new.day=(now() at time zone 'Africa/Cairo')::date then
      for r in select b.patient_id, b.ticket_no,
          (select count(*) from appointments c where c.doctor_id=b.doctor_id and c.day=b.day and c.status in ('pending','confirmed') and c.slot<b.slot) as ahead
        from appointments b where b.doctor_id=new.doctor_id and b.day=new.day and b.status in ('pending','confirmed') and b.slot>new.slot loop
        if r.ahead<=2 then
          perform push_to(r.patient_id, case when r.ahead=0 then 'دورك دلوقتي 🔔' else 'اقترب دورك ⏰' end,
            'رقم كشفك '||coalesce(r.ticket_no,r.ahead+1)||case when r.ahead>0 then ' · متبقي قبلك '||r.ahead||' كشف' else '' end);
        end if;
      end loop;
    end if;
  end if;
  return new;
end $$;

-- 4) استرجاع كلمة السر بكود SMS
create table if not exists reset_codes(phone text primary key, code_hash text not null, expires_at timestamptz not null, tries int not null default 0, created_at timestamptz not null default now());
alter table reset_codes enable row level security;
create or replace function uid_by_email(e text) returns uuid language sql security definer set search_path=public,auth as $$ select id from auth.users where email=e limit 1 $$;
revoke all on function uid_by_email(text) from public, anon, authenticated;
grant execute on function uid_by_email(text) to service_role;
