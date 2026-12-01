-- شغّله في Supabase > SQL Editor بعد update.sql. غيّر CHANGE_ME_SECRET (نفس قيمة PUSH_SECRET في الـ Function)
create extension if not exists pg_net with schema extensions;

drop table if exists push_subs cascade;
create table push_subs(
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text unique not null, p256dh text not null, auth_key text not null,
  created_at timestamptz default now());
alter table push_subs enable row level security;  -- بدون policies: الوصول من الدوال والسيرفر فقط

create or replace function save_push(ep text,p text,a text) returns void language sql security definer set search_path=public as $$
  insert into push_subs(user_id,endpoint,p256dh,auth_key) values(auth.uid(),ep,p,a)
  on conflict(endpoint) do update set user_id=auth.uid(),p256dh=excluded.p256dh,auth_key=excluded.auth_key $$;
create or replace function drop_push(ep text) returns void language sql security definer set search_path=public as $$
  delete from push_subs where endpoint=ep and user_id=auth.uid() $$;
grant execute on function save_push(text,text,text), drop_push(text) to authenticated;

create or replace function push_to(uid uuid,t text,b text) returns void language plpgsql security definer set search_path=public,extensions as $$
begin
  perform net.http_post(url:='https://kkdmcgpqjgdcsjmvsidi.supabase.co/functions/v1/send-push',
    headers:=jsonb_build_object('Content-Type','application/json','x-push-secret','CHANGE_ME_SECRET'),
    body:=jsonb_build_object('user_id',uid,'title',t,'body',b));
end $$;
revoke all on function push_to(uuid,text,text) from public, anon, authenticated;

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
drop trigger if exists trg_appt_push on appointments;
create trigger trg_appt_push after insert or update on appointments for each row execute function appt_push();
