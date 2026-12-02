import { createClient } from 'npm:@supabase/supabase-js@2';
const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Content-Type': 'application/json' };
const J = (o: unknown) => new Response(JSON.stringify(o), { headers: cors });
const nz = (s: string) => (s || '').toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه').replace(/\s+/g, ' ').trim();

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const body = await req.json().catch(() => ({}));
  const phone = String(body.phone ?? '');
  const name = String(body.name ?? '').replace(/\s+/g, ' ').trim();
  const password = String(body.password ?? '');
  if (!/^01[0-9]{9}$/.test(phone)) return J({ error: 'رقم الموبايل لازم يكون 11 رقم ويبدأ بـ 01' });
  if (name.length < 3 || name.length > 80) return J({ error: 'اكتب اسمك بالكامل (3 حروف على الأقل)' });

  // حماية من التخمين: 5 محاولات اسم غلط لكل رقم كل 15 دقيقة
  const { data: row } = await db.from('reset_codes').select('*').eq('phone', phone).maybeSingle();
  const locked = row && new Date(row.expires_at) > new Date();
  if (locked && row.tries >= 5) return J({ error: 'محاولات كتير غلط. جرّب بعد ربع ساعة.' });
  const wrong = async (msg = 'الاسم مش مطابق للرقم ده. اكتب نفس الاسم اللي سجلت بيه أول مرة.') => {
    await db.from('reset_codes').upsert({ phone, code_hash: '-', tries: (locked ? row.tries : 0) + 1, expires_at: new Date(Date.now() + 15 * 60000).toISOString() });
    return J({ error: msg });
  };

  const pem = phone + '@p.dokturak.app';
  let email: string | null = null;

  // الرقم ممكن يكون متخزن بأشكال مختلفة
  const variants = [phone, '+2' + phone, '2' + phone, '002' + phone];
  const { data: profs } = await db.from('profiles').select('id,full_name,role').in('phone', variants);
  const patients = profs ?? [];
  const isStaff = (r: string) => r === 'doctor' || r === 'admin';
  // ملحوظة: نفس الرقم ممكن يبقى دكتور ومريض في نفس الوقت (حسابين منفصلين)، فمفيش منع هنا.

  if (patients.length) {
    const matches = patients.filter((p) => nz(p.full_name) === nz(name));
    if (!matches.length) return wrong();
    // المريض العادي بالاسم والرقم. الدكتور/الأدمن لازم كلمة سر.
    const staff = matches.filter((m) => isStaff(m.role));
    let pool = matches.filter((m) => !isStaff(m.role));
    const useStaff = !!(password && staff.length);
    if (useStaff) pool = staff;
    else if (!pool.length) return J({ needs_password: true });
    // لو أكتر من حساب بنفس الاسم: ندخل على اللي عليه حجوزات أكتر، وبعده الأقدم
    const ranked: { n: number; t: string; u: any }[] = [];
    for (const m of pool) {
      const { count } = await db.from('appointments').select('id', { count: 'exact', head: true }).eq('patient_id', m.id);
      const { data } = await db.auth.admin.getUserById(m.id);
      ranked.push({ n: count ?? 0, t: data?.user?.created_at ?? '', u: data?.user });
    }
    ranked.sort((x, y) => y.n - x.n || x.t.localeCompare(y.t));
    for (const r of ranked) {
      if (r.u?.email) { email = r.u.email; break; }
    }
    if (useStaff) {
      if (!email) return J({ error: 'تعذر فتح الحساب ده. تواصل مع الإدارة.' });
      const anon = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, { auth: { persistSession: false, autoRefreshToken: false } });
      const { error: pwErr } = await anon.auth.signInWithPassword({ email, password });
      if (pwErr) return wrong('كلمة السر غلط.');
    }
    // حساب زائر قديم (من غير إيميل): نحوّله لحساب بالرقم
    if (!email) {
      for (const r of ranked) {
        if (!r.u) continue;
        for (const em of [pem, phone + '@pt.dokturak.app']) {
          const { error } = await db.auth.admin.updateUserById(r.u.id, { email: em, email_confirm: true });
          if (!error) { email = em; break; }
        }
        if (email) break;
      }
    }
    if (!email) return J({ error: 'مقدرناش نفتح الحساب ده. جرّب تاني أو تواصل مع الإدارة.' });
  } else {
    // أول مرة: إنشاء حساب مريض جديد (حساب منفصل عن حساب الدكتور/الأدمن لو نفس الرقم)
    type R = { email?: string; error?: 'taken' | 'wrong' | 'create' };
    const tryCreate = async (em: string): Promise<R> => {
      const { data, error } = await db.auth.admin.createUser({ email: em, email_confirm: true, password: crypto.randomUUID() + crypto.randomUUID() });
      if (!error && data?.user) {
        const { error: pe } = await db.from('profiles').upsert({ id: data.user.id, role: 'patient', full_name: name, phone }, { onConflict: 'id' });
        if (pe) { await db.auth.admin.deleteUser(data.user.id); return { error: 'create' }; }
        return { email: em };
      }
      if (/already|registered|exists/i.test(error?.message ?? '')) {
        // الإيميل ده موجود: لو بتاع مريض (بروفايله اتمسح) نرجّعه، ولو بتاع دكتور/أدمن نجرّب إيميل تاني
        const { data: gl } = await db.auth.admin.generateLink({ type: 'magiclink', email: em });
        const eid = gl?.user?.id;
        if (!eid) return { error: 'taken' };
        const { data: ep } = await db.from('profiles').select('id,role,full_name').eq('id', eid).maybeSingle();
        if (ep && ep.role !== 'patient') return { error: 'taken' };
        if (ep && nz(ep.full_name) !== nz(name)) return { error: 'wrong' };
        if (!ep) {
          const { error: pe } = await db.from('profiles').upsert({ id: eid, role: 'patient', full_name: name, phone }, { onConflict: 'id' });
          if (pe) return { error: 'create' };
        }
        return { email: em };
      }
      return { error: 'create' };
    };
    let res = await tryCreate(pem);
    if (res.error === 'taken') res = await tryCreate(phone + '@pt.dokturak.app');
    if (res.error === 'wrong') return wrong();
    if (res.error === 'taken') return J({ error: 'الرقم ده مرتبط بحساب تاني. تواصل مع الإدارة.' });
    if (res.error || !res.email) return J({ error: 'تعذر إنشاء الحساب، جرّب تاني.' });
    email = res.email;
  }

  const { data: link, error: le } = await db.auth.admin.generateLink({ type: 'magiclink', email: email! });
  if (le || !link?.properties?.hashed_token) return J({ error: 'تعذر الدخول، جرّب تاني.' });
  await db.from('reset_codes').delete().eq('phone', phone);
  return J({ token_hash: link.properties.hashed_token });
});
