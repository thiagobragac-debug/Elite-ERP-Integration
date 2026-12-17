/* eslint-disable @typescript-eslint/no-explicit-any */
import { clienteServico } from '../_shared/cobranca-edge.ts';

// SAAS-10 — exclusão definitiva das contas que o dono pediu para encerrar (agendadas para 30 dias).
// Chamada só pelo agendador do banco (pg_cron → pg_net) com o segredo no cabeçalho x-cron-key (mesmo segredo do
// CEPEA: CRON_SECRET). Para cada conta vencida: apaga os arquivos dela em TODOS os buckets (pasta com o id da
// empresa e, pelo banco, os que estão fora dessa pasta mas são da conta) e só então chama delete_tenant_definitivo (dados, logins e guarda fiscal). Falha em uma conta não
// impede as outras; a conta que falhou fica agendada e será tentada de novo no dia seguinte.

const json = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

function segredoConfere(): (req: Request) => boolean {
  return (req) => {
    const esperado = Deno.env.get('CRON_SECRET') ?? '';
    const enviado = req.headers.get('x-cron-key') ?? '';
    if (esperado.length === 0 || esperado.length !== enviado.length) {
      return false;
    }
    let diff = 0;
    for (let i = 0; i < esperado.length; i++) {
      diff |= esperado.charCodeAt(i) ^ enviado.charCodeAt(i);
    }
    return diff === 0;
  };
}

async function listarArquivos(supabase: any, bucket: string, prefixo: string): Promise<string[]> {
  const achados: string[] = [];
  for (let de = 0; ; de += 100) {
    const { data, error } = await supabase.storage
      .from(bucket)
      .list(prefixo, { limit: 100, offset: de });
    if (error) {
      throw new Error(error.message);
    }
    for (const item of data ?? []) {
      const caminho = `${prefixo}/${item.name}`;
      if (item.id === null) {
        achados.push(...(await listarArquivos(supabase, bucket, caminho)));
      } else {
        achados.push(caminho);
      }
    }
    if (!data || data.length < 100) {
      return achados;
    }
  }
}

async function apagarArquivosDaConta(supabase: any, tenantId: string): Promise<number> {
  const { data: buckets, error } = await supabase.storage.listBuckets();
  if (error) {
    throw new Error(error.message);
  }
  let apagados = 0;
  for (const b of buckets ?? []) {
    const arquivos = await listarArquivos(supabase, b.id, tenantId);
    for (let i = 0; i < arquivos.length; i += 100) {
      const lote = arquivos.slice(i, i + 100);
      const r = await supabase.storage.from(b.id).remove(lote);
      if (r.error) {
        throw new Error(`${b.id}: ${r.error.message}`);
      }
      apagados += lote.length;
    }
  }
  // Arquivos da conta que NÃO estão na pasta {tenant_id}/ (marcados com o tenant ou enviados só por usuários desta conta):
  // a lista vem do banco (fn_saas_arquivos_soltos_da_conta) e a remoção passa pela API do Storage.
  const { data: soltos, error: erroSoltos } = await supabase.rpc(
    'fn_saas_arquivos_soltos_da_conta',
    {
      p_tenant: tenantId,
    }
  );
  if (erroSoltos) {
    throw new Error(`arquivos fora da pasta: ${erroSoltos.message}`);
  }
  const porBucket = new Map<string, string[]>();
  for (const o of (soltos ?? []) as Array<{ bucket_id: string; name: string }>) {
    porBucket.set(o.bucket_id, [...(porBucket.get(o.bucket_id) ?? []), o.name]);
  }
  for (const [bucket, nomes] of porBucket) {
    for (let i = 0; i < nomes.length; i += 100) {
      const lote = nomes.slice(i, i + 100);
      const r = await supabase.storage.from(bucket).remove(lote);
      if (r.error) {
        throw new Error(`${bucket}: ${r.error.message}`);
      }
      apagados += lote.length;
    }
  }
  return apagados;
}

Deno.serve(async (req) => {
  if (!segredoConfere()(req)) {
    return json({ success: false, error: 'unauthorized' }, 401);
  }
  const supabase = clienteServico();
  const { data: ids, error } = await supabase.rpc('fn_saas_tenants_para_excluir');
  if (error) {
    console.error('Lista de contas a excluir indisponível:', error);
    return json({ success: false, error: 'lista indisponível' }, 500);
  }
  const resultado: Array<Record<string, unknown>> = [];
  for (const raw of ids ?? []) {
    const tenantId = typeof raw === 'string' ? raw : (Object.values(raw ?? {})[0] as string);
    try {
      const arquivos = await apagarArquivosDaConta(supabase, tenantId);
      const { data, error: erroExclusao } = await supabase.rpc('delete_tenant_definitivo', {
        p_tenant: tenantId,
      });
      if (erroExclusao) {
        throw new Error(erroExclusao.message);
      }
      resultado.push({ tenant_id: tenantId, ok: true, arquivos_apagados: arquivos, ...data });
    } catch (e) {
      console.error('Exclusão da conta falhou:', tenantId, e);
      resultado.push({
        tenant_id: tenantId,
        ok: false,
        erro: String((e as Error)?.message ?? e).slice(0, 200),
      });
    }
  }
  return json({ success: true, processadas: resultado.length, resultado });
});
