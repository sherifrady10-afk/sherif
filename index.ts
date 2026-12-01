import { createClient } from 'npm:@supabase/supabase-js@2';
const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Content-Type': 'application/json' };
const J = (o: unknown) => new Response(JSON.stringify(o), { headers: cors });
const nz = (s: string) => (s || '').toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه').replace(/\s+/g, ' ').trim();
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const { phone, name } = await req.json();
  if (!/^01[0-9]{9}$/.test(phone ?? '') || !name) return J({ error: 'اكتب الرقم والاسم' });
  const { data: row } = await db.from('reset_codes').select('*').eq('phone', phone).maybeSingle();
  const locked = row && new Date(row.expires_at) > new Date();
  if (locked && row.tries >= 5) return J({ error: 'محاولات كتير، جرّب بعد ربع ساعة' });
  const fail = async (msg = 'الاسم أو الرقم مش مطابق لحساب مريض مسجل') => {
    await db.from('reset_codes').upsert({ phone, code_hash: '-', tries: (locked ? row.tries : 0) + 1, expires_at: new Date(Date.now() + 15 * 60000).toISOString() });
    return J({ error: msg });
  };
  const email = phone + '@dokturak.app';
  // كل البروفايلات اللي بنفس الرقم (حسابات مسجلة أو حسابات زائر قديمة)
  const { data: profs } = await db.from('profiles').select('id,full_name,role').eq('phone', phone);
  const cands = (profs ?? []).filter((p) => nz(p.full_name) === nz(name));
  if (!cands.length) return fail();
  if (cands.every((p) => p.role !== 'patient')) return fail('حساب الدكتور بيدخل بكلمة السر');
  const cand = cands.filter((p) => p.role === 'patient');
  let target: string | null = null;
  for (const p of cand) { // الحسابات اللي ليها إيميل الأول
    const { data } = await db.auth.admin.getUserById(p.id);
    if (data?.user?.email === email) { target = email; break; }
  }
  if (!target) { // حساب زائر قديم: نحوّله لحساب برقم الموبايل
    for (const p of cand) {
      const { data } = await db.auth.admin.getUserById(p.id);
      if (data?.user && !data.user.email) {
        const { error } = await db.auth.admin.updateUserById(p.id, { email, email_confirm: true });
        if (!error) { target = email; break; }
      }
    }
  }
  if (!target) return fail('مقدرناش نفتح الحساب ده، تواصل مع الإدارة');
  const { data, error } = await db.auth.admin.generateLink({ type: 'magiclink', email: target });
  if (error || !data?.properties?.hashed_token) return J({ error: 'تعذر فتح الحساب' });
  await db.from('reset_codes').delete().eq('phone', phone);
  return J({ token_hash: data.properties.hashed_token });
});
