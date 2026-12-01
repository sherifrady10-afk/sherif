-- شغّل الملف ده مرة واحدة في SQL Editor (بعد الملفات اللي قبله)

-- 1) الحجز بفترة (صباحي/مسائي): رقم الكشف ثابت لكل فترة، والسيرفر بيحدد الوقت الداخلي لوحده
create or replace function set_ticket() returns trigger language plpgsql security definer set search_path=public as $$
declare n int; pm boolean := new.slot >= time '14:00';
begin
  perform pg_advisory_xact_lock(hashtext(new.doctor_id::text||new.day::text));
  select coalesce(max(ticket_no),0)+1 into n from appointments
   where doctor_id=new.doctor_id and day=new.day and (slot >= time '14:00')=pm;
  new.ticket_no := n;
  new.slot := new.slot + ((n-1)||' minutes')::interval;
  return new;
end $$;

-- 2) إشعارات بالفترة بدل الساعة
create or replace function appt_push() returns trigger language plpgsql security definer set search_path=public,extensions as $$
declare r record; who uuid:=auth.uid(); pn text; tm text:=(case when new.slot>=time '14:00' then 'مسائي' else 'صباحي' end);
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

-- 3) حفظ بيانات الحساب
create or replace function update_account(p_name text, p_city text default null, p_price numeric default null, p_cphone text default null)
returns void language plpgsql security definer set search_path=public as $$
declare r text;
begin
  select role::text into r from profiles where id=auth.uid();
  if r is null then raise exception 'no profile'; end if;
  update profiles set full_name=p_name where id=auth.uid();
  if r='doctor' then
    update doctors set full_name=regexp_replace(p_name,'^د\.?\s*',''),
      city=coalesce(p_city,city), price=coalesce(p_price,price), clinic_phone=coalesce(p_cphone,clinic_phone)
    where id=auth.uid();
  end if;
end $$;
grant execute on function update_account(text,text,numeric,text) to authenticated;

-- 4) حذف الحسابات نهائيًا (حسابي / الأدمن)
create or replace function _purge_user(u uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  begin delete from reviews where doctor_id=u or patient_id=u; exception when others then null; end;
  begin delete from blocked_days where doctor_id=u; exception when others then null; end;
  begin delete from appointments where doctor_id=u or patient_id=u; exception when others then null; end;
  begin delete from push_subs where user_id=u; exception when others then null; end;
  begin delete from doctors where id=u; exception when others then null; end;
  begin delete from profiles where id=u; exception when others then null; end;
  delete from auth.users where id=u;
end $$;
revoke all on function _purge_user(uuid) from public, anon, authenticated;

create or replace function delete_my_account() returns void language plpgsql security definer set search_path=public as $$
begin perform _purge_user(auth.uid()); end $$;

create or replace function admin_delete_user(uid uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from profiles where id=auth.uid() and role::text='admin') then raise exception 'not allowed'; end if;
  if uid=auth.uid() then raise exception 'cannot delete yourself'; end if;
  perform _purge_user(uid);
end $$;

create or replace function admin_users() returns table(id uuid, full_name text, phone text, role text)
language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from profiles where profiles.id=auth.uid() and profiles.role::text='admin') then return; end if;
  return query select p.id, p.full_name::text, p.phone::text, p.role::text from profiles p order by p.role::text, p.full_name limit 500;
end $$;
grant execute on function delete_my_account(), admin_delete_user(uuid), admin_users() to authenticated;
