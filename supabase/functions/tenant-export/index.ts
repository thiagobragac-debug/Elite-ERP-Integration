/* eslint-disable @typescript-eslint/no-explicit-any */
import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { strToU8, zipSync } from 'npm:fflate@0.8.2';
import {
  clienteServico,
  corsHeaders,
  respostaJson,
  usuarioDaRequisicao,
} from '../_shared/cobranca-edge.ts';
import { exigirAdminDoTenant } from '../_shared/exigir-admin-tenant.ts';
import {
  carimboDeArquivo,
  manifestoCsv,
  montarCsv,
  nomeDoCsv,
  textoLeiaMe,
  type ResumoTabela,
} from '../_shared/exportacao.ts';

// SAAS-10 — "Exportar todos os meus dados" (LGPD, portabilidade). Gera um ZIP com um CSV por tabela da empresa
// (catálogo do banco: fn_tenant_export_catalogo, sem segredos), grava no bucket privado `exports/{tenant_id}/`
// e devolve um link assinado de 24 h. Disponível também com teste vencido ou conta cancelada.
// Corpo: { tenant_id }. Resposta: { url, expira_em, tabelas, linhas, tamanho_bytes }.

const PAGINA = 1000;
const SIMULTANEAS = 6;
const INTERVALO_MINIMO_MS = 5 * 60 * 1000; // evita gerar o ZIP em loop
const GUARDA_DOS_ARQUIVOS_MS = 2 * 24 * 60 * 60 * 1000; // o link dura 24 h; arquivo com mais de 2 dias é apagado

async function lerTabela(
  supabase: ReturnType<typeof clienteServico>,
  tenantId: string,
  tabela: string,
  colunas: string[]
): Promise<Array<Record<string, unknown>>> {
  const todas: Array<Record<string, unknown>> = [];
  const ordem = colunas.includes('id') ? 'id' : colunas[0];
  for (let de = 0; ; de += PAGINA) {
    const { data, error } = await supabase
      .from(tabela)
      .select(colunas.map((c) => `"${c}"`).join(','))
      .eq('tenant_id', tenantId)
      .order(ordem, { ascending: true })
      .range(de, de + PAGINA - 1);
    if (error) {
      throw new Error(error.message);
    }
    todas.push(...((data ?? []) as Array<Record<string, unknown>>));
    if (!data || data.length < PAGINA) {
      return todas;
    }
  }
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  try {
    const corpo = await req.json().catch(() => ({}));
    const tenantId = corpo?.tenant_id;
    if (!tenantId) {
      return respostaJson({ error: 'Informe o tenant_id.' }, 400);
    }
    const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
    if (negado) {
      return negado;
    }

    const supabase = clienteServico();
    const { data: empresa } = await supabase
      .from('tenants')
      .select('id, nome, document, email, plano, status, valid_until, created_at')
      .eq('id', tenantId)
      .maybeSingle();
    if (!empresa) {
      return respostaJson({ error: 'Organização não encontrada.' }, 404);
    }

    const recente = await supabase
      .from('audit_logs')
      .select('created_at')
      .eq('tenant_id', tenantId)
      .eq('action', 'EXPORT_TENANT')
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (
      recente.data?.created_at &&
      Date.now() - new Date(recente.data.created_at).getTime() < INTERVALO_MINIMO_MS
    ) {
      return respostaJson(
        {
          error: 'Uma exportação foi gerada há poucos minutos. Use o link dela ou espere um pouco.',
        },
        429
      );
    }

    const { data: catalogo, error: erroCatalogo } = await supabase.rpc('fn_tenant_export_catalogo');
    if (erroCatalogo || !Array.isArray(catalogo) || catalogo.length === 0) {
      console.error('Catálogo da exportação indisponível:', erroCatalogo);
      return respostaJson({ error: 'Não foi possível preparar a exportação agora.' }, 500);
    }

    const agora = new Date();
    const arquivos: Record<string, Uint8Array> = {};
    const resumo: ResumoTabela[] = [];
    arquivos['empresa.csv'] = strToU8(
      montarCsv(
        ['id', 'nome', 'document', 'email', 'plano', 'status', 'valid_until', 'created_at'],
        [empresa as Record<string, unknown>]
      )
    );

    const fila = [...catalogo] as Array<{ tabela: string; colunas: string[] }>;
    const trabalhadores = Array.from({ length: SIMULTANEAS }, async () => {
      for (let item = fila.shift(); item; item = fila.shift()) {
        try {
          const linhas = await lerTabela(supabase, tenantId, item.tabela, item.colunas);
          resumo.push({ tabela: item.tabela, linhas: linhas.length });
          if (linhas.length > 0) {
            arquivos[nomeDoCsv(item.tabela)] = strToU8(montarCsv(item.colunas, linhas));
          }
        } catch (e) {
          console.error('Exportação: tabela não lida', item.tabela, e);
          resumo.push({ tabela: item.tabela, linhas: 0, erro: 'não foi possível ler' });
        }
      }
    });
    await Promise.all(trabalhadores);
    resumo.sort((a, b) => a.tabela.localeCompare(b.tabela));

    arquivos['manifesto.csv'] = strToU8(manifestoCsv(resumo));
    arquivos['LEIA-ME.txt'] = strToU8(textoLeiaMe(String(empresa.nome ?? ''), agora, resumo));
    const zip = zipSync(arquivos, { level: 6 });

    const caminho = `${tenantId}/dados-${carimboDeArquivo(agora)}.zip`;
    const envio = await supabase.storage
      .from('exports')
      .upload(caminho, zip, { contentType: 'application/zip', upsert: false });
    if (envio.error) {
      console.error('Exportação: falha ao gravar o ZIP:', envio.error);
      return respostaJson(
        { error: 'Não foi possível gravar o arquivo agora. Tente de novo.' },
        500
      );
    }
    const link = await supabase.storage.from('exports').createSignedUrl(caminho, 24 * 60 * 60, {
      download: 'meus-dados-tauze.zip',
    });
    if (link.error || !link.data?.signedUrl) {
      console.error('Exportação: link não gerado:', link.error);
      return respostaJson({ error: 'Não foi possível gerar o link agora. Tente de novo.' }, 500);
    }

    // Limpeza de melhor esforço: arquivos antigos desta empresa (o link de 24 h já expirou).
    try {
      const { data: antigos } = await supabase.storage
        .from('exports')
        .list(tenantId, { limit: 100 });
      const velhos = (antigos ?? [])
        .filter(
          (a: any) =>
            a.name &&
            `${tenantId}/${a.name}` !== caminho &&
            a.created_at &&
            agora.getTime() - new Date(a.created_at).getTime() > GUARDA_DOS_ARQUIVOS_MS
        )
        .map((a: any) => `${tenantId}/${a.name}`);
      if (velhos.length > 0) {
        await supabase.storage.from('exports').remove(velhos);
      }
    } catch (e) {
      console.error('Exportação: limpeza dos arquivos antigos falhou:', e);
    }

    const linhasTotal = resumo.reduce((s, t) => s + t.linhas, 0);
    const usuario = await usuarioDaRequisicao(req);
    await supabase
      .from('audit_logs')
      .insert([
        {
          tenant_id: tenantId,
          user_id: usuario?.id ?? null,
          user_email: usuario?.email ?? null,
          action: 'EXPORT_TENANT',
          entity: 'tenants',
          entity_id: tenantId,
          description: 'Exportação completa dos dados da empresa (ZIP com CSV por tabela).',
          new_data: {
            arquivo: caminho,
            tabelas: resumo.length,
            tabelas_com_dados: resumo.filter((t) => t.linhas > 0).length,
            linhas: linhasTotal,
            tabelas_com_erro: resumo.filter((t) => t.erro).map((t) => t.tabela),
          },
        },
      ])
      .then(
        () => null,
        (e: unknown) => console.error('Exportação: auditoria não gravada:', e)
      );

    return respostaJson({
      url: link.data.signedUrl,
      expira_em: new Date(agora.getTime() + 24 * 60 * 60 * 1000).toISOString(),
      tabelas: resumo.filter((t) => t.linhas > 0).length,
      linhas: linhasTotal,
      tamanho_bytes: zip.byteLength,
      tabelas_com_erro: resumo.filter((t) => t.erro).map((t) => t.tabela),
    });
  } catch (e) {
    console.error('Erro na exportação:', e);
    return respostaJson(
      { error: 'Não foi possível gerar a exportação agora. Tente de novo.' },
      500
    );
  }
});
