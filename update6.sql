-- شغّل الملف ده في Supabase > SQL Editor (بعد update5.sql)
-- بيعمل دالتين آمنتين: الدكتور يعدّل عيادته هو بس، من غير ما يعتمد على صلاحيات الجدول.

create or replace function public.doctor_set_closed(p_closed boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.doctors set booking_closed = p_closed where id = auth.uid();
  if not found then
    raise exception 'مفيش حساب دكتور لليوزر ده';
  end if;
end $$;

create or replace function public.doctor_save_settings(p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.doctors set
    price        = case when p ? 'price'        then (p->>'price')::numeric         else price        end,
    city         = case when p ? 'city'         then p->>'city'                      else city         end,
    bio          = case when p ? 'bio'          then p->>'bio'                       else bio          end,
    address      = case when p ? 'address'      then p->>'address'                   else address      end,
    clinic_phone = case when p ? 'clinic_phone' then p->>'clinic_phone'              else clinic_phone end,
    open1        = case when p ? 'open1'        then (p->>'open1')::numeric          else open1        end,
    close1       = case when p ? 'close1'       then (p->>'close1')::numeric         else close1       end,
    open2        = case when p ? 'open2'        then (p->>'open2')::numeric          else open2        end,
    close2       = case when p ? 'close2'       then (p->>'close2')::numeric         else close2       end,
    days_off     = case when p ? 'days_off'     then array(select jsonb_array_elements_text(p->'days_off')::int) else days_off end,
    map_url      = case when p ? 'map_url'      then p->>'map_url'                   else map_url      end,
    max_daily    = case when p ? 'max_daily'    then (p->>'max_daily')::int          else max_daily    end,
    lat          = case when p ? 'lat'          then (p->>'lat')::double precision   else lat          end,
    lng          = case when p ? 'lng'          then (p->>'lng')::double precision   else lng          end,
    photo_url    = case when p ? 'photo_url'    then p->>'photo_url'                 else photo_url    end
  where id = auth.uid();
  if not found then
    raise exception 'مفيش حساب دكتور لليوزر ده';
  end if;
end $$;

revoke all on function public.doctor_set_closed(boolean) from public;
revoke all on function public.doctor_save_settings(jsonb) from public;
grant execute on function public.doctor_set_closed(boolean) to authenticated;
grant execute on function public.doctor_save_settings(jsonb) to authenticated;

notify pgrst, 'reload schema';
