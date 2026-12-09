import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Entrada com proteção contra tentativa em massa (aba Segurança › "bloquear após tentativas").
// O app chama esta função em vez do Supabase direto: conta as falhas por e-mail E por IP, bloqueia
// temporariamente e devolve a sessão. A mensagem é sempre genérica — não diz se o e-mail existe nem
// quantas tentativas faltam.
//  - e-mail: 5 falhas em 15 min bloqueiam por 10 min (só se a organização mantém a chave ligada);
//  - IP: 20 falhas em 15 min bloqueiam por 10 min (cobre quem testa muitos e-mails do mesmo lugar).

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

const LIMITE_EMAIL = 5;
const LIMITE_IP = 20;
const JANELA_MS = 15 * 60 * 1000;
const BLOQUEIO_MS = 10 * 60 * 1000;
const MSG_INVALIDO = 'E-mail ou senha incorretos.';

type Registro = {
  email: string;
  attempts: number;
  last_attempt: string | null;
  locked_until: string | null;
};

const minutosRestantes = (ate: string) =>
  Math.max(1, Math.ceil((new Date(ate).getTime() - Date.now()) / 60000));

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const body = await req.json();
    const email = String(body?.email ?? '')
      .trim()
      .toLowerCase();
    const password = String(body?.password ?? '');
    if (!email || !password) {
      return json({ error: 'Informe e-mail e senha.' });
    }

    const url = Deno.env.get('SUPABASE_URL') ?? '';
    const admin = createClient(
      url,
      Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      {
        auth: { autoRefreshToken: false, persistSession: false },
      }
    );

    // cf-connecting-ip é posto pela borda e o cliente não consegue forjar; x-forwarded-for é só reserva.
    const ip =
      req.headers.get('cf-connecting-ip')?.trim() ||
      (req.headers.get('x-forwarded-for') ?? '').split(',')[0].trim() ||
      'desconhecido';
    const chaveIp = `ip:${ip}`;

    // A organização pode desligar o bloqueio (tenant_security_settings.block_3_attempts).
    let bloqueioLigado = true;
    const { data: perfil } = await admin
      .from('profiles')
      .select('tenant_id')
      .ilike('email', email)
      .limit(1)
      .maybeSingle();
    if (perfil?.tenant_id) {
      const { data: cfg } = await admin
        .from('tenant_security_settings')
        .select('block_3_attempts')
        .eq('tenant_id', perfil.tenant_id)
        .maybeSingle();
      if (cfg && cfg.block_3_attempts === false) {
        bloqueioLigado = false;
      }
    }

    const { data: registros } = await admin
      .from('failed_logins')
      .select('*')
      .in('email', [email, chaveIp]);
    const porChave = new Map<string, Registro>(
      (registros ?? []).map((r: Registro) => [r.email, r])
    );
    const regEmail = porChave.get(email);
    const regIp = porChave.get(chaveIp);

    if (bloqueioLigado) {
      for (const r of [regEmail, regIp]) {
        if (r?.locked_until && new Date(r.locked_until) > new Date()) {
          return json({
            error: `Muitas tentativas incorretas. Tente de novo em ${minutosRestantes(r.locked_until)} minuto(s).`,
          });
        }
      }
    }

    const anon = createClient(
      url,
      Deno.env.get('APP_PUBLISHABLE_KEY') ?? Deno.env.get('SUPABASE_ANON_KEY') ?? '',
      {
        auth: { autoRefreshToken: false, persistSession: false },
      }
    );
    const { data: authData, error: authError } = await anon.auth.signInWithPassword({
      email,
      password,
    });

    if (authError) {
      const registrar = async (chave: string, reg: Registro | undefined, limite: number) => {
        // Balde furado: cada falha antiga "esfria" com o tempo (uma a cada JANELA/limite). Assim um
        // escritório inteiro atrás do mesmo IP, errando de vez em quando ao longo do dia, não chega ao
        // limite; só quem erra em sequência rápida chega.
        const passou = reg?.last_attempt
          ? Date.now() - new Date(reg.last_attempt).getTime()
          : JANELA_MS;
        const esfriou = Math.floor(passou / (JANELA_MS / limite));
        const tentativas = Math.max(0, (reg?.attempts ?? 0) - esfriou) + 1;
        await admin.from('failed_logins').upsert({
          email: chave,
          attempts: tentativas,
          last_attempt: new Date().toISOString(),
          locked_until:
            bloqueioLigado && tentativas >= limite
              ? new Date(Date.now() + BLOQUEIO_MS).toISOString()
              : null,
        });
        return tentativas;
      };
      await registrar(email, regEmail, LIMITE_EMAIL);
      await registrar(chaveIp, regIp, LIMITE_IP);
      return json({ error: MSG_INVALIDO });
    }

    // Acertou: zera o contador do e-mail (o do IP não, para quem erra e acerta alternando não escapar).
    if (regEmail) {
      await admin.from('failed_logins').delete().eq('email', email);
    }
    return json({ session: authData.session, user: authData.user });
  } catch {
    return json({ error: 'Não foi possível entrar agora. Tente de novo em instantes.' }, 500);
  }
});
