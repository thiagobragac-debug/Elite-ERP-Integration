import { createClient } from 'jsr:@supabase/supabase-js@2';
import { classificarColeta, lerWidget, type Cotacao, type FonteCotacao } from './coleta.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

// ─── Indicadores CEPEA ───────────────────────────────────────────────────────
const INDICATORS = [
  { id: 2, name: 'boi_gordo_cepea', label: 'Boi Gordo (@)' },
  { id: 8, name: 'bezerro_ms_cepea', label: 'Bezerro MS (cab)' },
  { id: 3, name: 'bezerro_sp_cepea', label: 'Bezerro SP (cab)' },
  { id: 77, name: 'milho_cepea', label: 'Milho (saca 60kg)' },
];

// ─── Parâmetros de contingência ──────────────────────────────────────────────
const MAX_RETRIES = 3; // tentativas por indicador
const RETRY_DELAY_MS = 4000; // espera entre tentativas (4s)
const FETCH_TIMEOUT_MS = 15000; // timeout por requisição CEPEA

// ─── Utilitários ─────────────────────────────────────────────────────────────
const sleep = (ms: number) =>
  new Promise<void>((resolve) => {
    setTimeout(resolve, ms);
  });

// ─── Fetch com timeout ───────────────────────────────────────────────────────
async function fetchWithTimeout(url: string, ms: number): Promise<Response> {
  const controller = new AbortController();
  const id = setTimeout(() => controller.abort(), ms);
  try {
    return await fetch(url, {
      signal: controller.signal,
      headers: { 'User-Agent': 'Mozilla/5.0 (compatible; TauzeBot/1.0)' },
    });
  } finally {
    clearTimeout(id);
  }
}

// ─── Fonte atual: widget público do CEPEA ────────────────────────────────────
const fonteWidget: FonteCotacao = {
  fonte: 'CEPEA_WIDGET',
  async buscar(indicador: string): Promise<Cotacao | null> {
    const id = INDICATORS.find((i) => i.name === indicador)?.id;
    if (!id) {
      return null;
    }
    const url = `https://cepea.org.br/br/widgetproduto.js.php?fonte=arial&tamanho=10&largura=400px&corfundo=transparent&cortexto=333333&corlinha=cccccc&id_indicador[]=${id}`;
    for (let tentativa = 1; tentativa <= MAX_RETRIES; tentativa++) {
      try {
        const resp = await fetchWithTimeout(url, FETCH_TIMEOUT_MS);
        if (!resp.ok) {
          throw new Error(`HTTP ${resp.status}`);
        }
        const lida = lerWidget(indicador, await resp.text());
        if (lida === 'valor_invalido') {
          return null;
        }
        if (lida !== 'sem_tabela') {
          return lida;
        }
      } catch (err) {
        console.warn(`[coleta] ${indicador} tentativa ${tentativa}:`, err);
      }
      if (tentativa < MAX_RETRIES) {
        await sleep(RETRY_DELAY_MS);
      }
    }
    return null;
  },
};

// Fontes disponíveis; `mercado_fonte.coletor` escolhe qual usar. A licenciada entra aqui (D-03).
const FONTES: Record<string, FonteCotacao> = { CEPEA_WIDGET: fonteWidget };

// ─── Handler principal ───────────────────────────────────────────────────────
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  // Autenticação própria: a função roda com verify_jwt=false e só aceita o agendador (pg_cron),
  // que envia o segredo no cabeçalho x-cron-key. Sem CRON_SECRET configurado, recusa tudo.
  const cronSecret = Deno.env.get('CRON_SECRET') ?? '';
  const enviado = req.headers.get('x-cron-key') ?? '';
  let igual = cronSecret.length > 0 && cronSecret.length === enviado.length;
  if (igual) {
    let diff = 0;
    for (let i = 0; i < cronSecret.length; i++) {
      diff |= cronSecret.charCodeAt(i) ^ enviado.charCodeAt(i);
    }
    igual = diff === 0;
  }
  if (!igual) {
    return new Response(JSON.stringify({ success: false, error: 'unauthorized' }), {
      status: 401,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }

  // Suporte a modo retry: { "retry_only_missing": true }
  let body: any = {};
  try {
    body = await req.json();
  } catch {
    /* sem body */
  }
  const retryOnlyMissing: boolean = body?.retry_only_missing === true;

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    (Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'))!
  );

  const json = (corpo: unknown, status = 200) =>
    new Response(JSON.stringify(corpo), {
      status,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });

  // ── Configuração da fonte e dia que se espera (Brasília, sem fim de semana e feriado) ──
  const [cfg, dia] = await Promise.all([
    supabase.from('mercado_fonte').select('coleta_ativa, coletor').maybeSingle(),
    supabase.rpc('mercado_dia_util_esperado'),
  ]);
  if (cfg.error || dia.error || !cfg.data || !dia.data) {
    const erro = cfg.error?.message ?? dia.error?.message ?? 'configuração da fonte ausente';
    await logExecution(supabase, { status: 'error', failed: INDICATORS.length, erro });
    return json({ success: false, error: erro }, 500);
  }
  if (!cfg.data.coleta_ativa) {
    // Coleta desligada pela administração: não chama o CEPEA.
    return json({ success: true, status: 'desligada' });
  }
  const esperado = String(dia.data);
  const fonte = FONTES[cfg.data.coletor];
  if (!fonte) {
    const erro = `fonte de cotação desconhecida: ${cfg.data.coletor}`;
    await logExecution(supabase, { status: 'error', failed: INDICATORS.length, esperado, erro });
    return json({ success: false, error: erro }, 500);
  }

  // ── O que já está em dia ─────────────────────────────────────────────────
  const { data: existing } = await supabase
    .from('market_quotes')
    .select('indicator')
    .gte('date', esperado)
    .in(
      'indicator',
      INDICATORS.map((i) => i.name)
    );
  const emDia = new Set((existing ?? []).map((r: any) => r.indicator));

  // A repescagem só busca o que falta; a coleta normal busca tudo.
  const pedidos = INDICATORS.map((i) => i.name).filter((n) => !retryOnlyMissing || !emDia.has(n));
  const pulados = INDICATORS.length - pedidos.length;
  if (pedidos.length === 0) {
    await logExecution(supabase, {
      status: 'skipped_all',
      skipped: pulados,
      esperado,
      details: { already_saved: [...emDia] },
    });
    return json({ success: true, status: 'skipped_all', esperado, skipped: pulados });
  }

  // ── Busca em paralelo (cada indicador com suas tentativas) ───────────────
  const lidas = await Promise.all(
    pedidos.map((p) => fonte.buscar(p).catch((): Cotacao | null => null))
  );
  const resumo = classificarColeta(pedidos, lidas, esperado, pulados);

  // ── Grava (a cotação atrasada também: pode ser correção ou dia que faltava) ─
  const linhas = lidas
    .filter((c): c is Cotacao => c !== null)
    .map((c) => ({ ...c, fonte: fonte.fonte }));
  let erro: string | null = null;
  if (linhas.length > 0) {
    const { error } = await supabase
      .from('market_quotes')
      .upsert(linhas, { onConflict: 'indicator,date' });
    erro = error?.message ?? null;
  }
  const status = erro ? 'error' : resumo.status;
  await logExecution(supabase, {
    status,
    ok: erro ? 0 : resumo.ok,
    stale: erro ? 0 : resumo.stale,
    failed: erro ? pedidos.length : resumo.failed,
    skipped: pulados,
    esperado,
    details: resumo.details,
    erro,
  });

  return json(
    {
      success: status === 'success' || status === 'partial',
      ...resumo,
      status,
      esperado,
      skipped: pulados,
      ...(erro ? { db_error: erro } : {}),
    },
    status === 'error' ? 502 : 200
  );
});

// ─── Salva log da execução no banco ─────────────────────────────────────────
async function logExecution(
  supabase: any,
  l: {
    status: string;
    ok?: number;
    stale?: number;
    failed?: number;
    skipped?: number;
    esperado?: string;
    details?: unknown;
    erro?: string | null;
  }
) {
  // supabase-js devolve o erro em vez de lançar: sem esta checagem o log se perdia em silêncio
  const { error } = await supabase.from('market_import_logs').insert({
    job_name: 'cepea-widget-scraper',
    status: l.status,
    indicators_ok: l.ok ?? 0,
    indicators_stale: l.stale ?? 0,
    indicators_failed: l.failed ?? 0,
    indicators_skipped: l.skipped ?? 0,
    dia_util_esperado: l.esperado ?? null,
    details: l.details ?? null,
    error_message: l.erro ?? null,
  });
  if (error) {
    console.error('[logExecution] Falha ao salvar log:', error.message);
  }
}
