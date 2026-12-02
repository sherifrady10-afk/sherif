-- شغّل الملف ده في Supabase > SQL Editor
-- الهدف: نفس رقم الموبايل يتسجل كدكتور وكمريض (حسابين منفصلين).
-- (اختياري) لو عايز تشوف الأرقام المكررة في profiles:
--   select phone, role, full_name, id from public.profiles
--   where phone in (select phone from public.profiles group by phone having count(*)>1) order by phone;

do $$
declare r record;
begin
  -- 1) أي قيد UNIQUE على عمود phone لوحده في profiles
  for r in
    select c.conname
    from pg_constraint c
    where c.conrelid = 'public.profiles'::regclass
      and c.contype = 'u'
      and array(select a.attname from pg_attribute a
                where a.attrelid = c.conrelid and a.attnum = any(c.conkey)
                order by a.attname) = array['phone']::name[]
  loop
    execute format('alter table public.profiles drop constraint %I', r.conname);
    raise notice 'اتشال القيد %', r.conname;
  end loop;

  -- 2) أي فهرس UNIQUE على phone لوحده (مش تابع لقيد)
  for r in
    select ic.relname
    from pg_index i
    join pg_class ic on ic.oid = i.indexrelid
    where i.indrelid = 'public.profiles'::regclass
      and i.indisunique and not i.indisprimary
      and i.indnatts = 1
      and not exists (select 1 from pg_constraint c where c.conindid = i.indexrelid)
      and (select a.attname from pg_attribute a
           where a.attrelid = i.indrelid and a.attnum = i.indkey[0]) = 'phone'
  loop
    execute format('drop index public.%I', r.relname);
    raise notice 'اتشال الفهرس %', r.relname;
  end loop;
end $$;

-- 3) فهرس عادي للبحث بالرقم
create index if not exists profiles_phone_idx on public.profiles (phone);

notify pgrst, 'reload schema';
