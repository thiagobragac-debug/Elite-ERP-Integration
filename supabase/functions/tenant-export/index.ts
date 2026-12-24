/* eslint-disable @typescript-eslint/no-explicit-any */
import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { strToU8, Zip, ZipDeflate } from 'npm:fflate@0.8.2';
import {
  clienteServico,
  corsHeaders,
  respostaJson,
  usuarioDaRequisicao,
} from '../_shared/cobranca-edge.ts';
import { exigirAdminDoTenant } from '../_shared/exigir-admin-tenant.ts';
import {
  cabecalhoCsv,
  carimboDeArquivo,
  gravarArquivoEmFluxo,
  linhasCsv,
  manifestoCsv,
  montarCsv,
  nomeDoCsv,
  textoLeiaMe,
  type ResumoTabela,
} from '../_shared/exportacao.ts';

// SAAS-10 — "Exportar todos os meus dados" (LGPD, portabilidade). Gera um ZIP com um CSV por tabela da empresa
// (catálogo do banco: fn_tenant_export_catalogo, sem segredos; montado em fluxo, uma página por vez), grava no bucket privado `exports/{tenant_id}/`
// e devolve um link assinado de 24 h. Disponível também com teste vencido ou conta cancelada.
// Corpo: { tenant_id }. Resposta: { url, expira_em, tabelas, linhas, tamanho_bytes }.

const PAGINA = 1000;
const INTERVALO_MINIMO_MS = 5 * 60 * 1000; // evita gerar o ZIP em loop
const GUARDA_DOS_ARQUIVOS_MS = 2 * 24 * 60 * 60 * 1000; // o link dura 24 h; arquivo com mais de 2 dias é apagado
const ADIANTADAS = 5; // primeiras páginas das próximas tabelas já pedidas enquanto a atual é compactada
const LIMITE_DO_ZIP_BYTES = 95 * 1024 * 1024; // o bucket 'exports' aceita até 100 MB por arquivo

type Linhas = Array<Record<string, unknown>>;

async function lerPagina(
  supabase: ReturnType<typeof clienteServico>,
  tenantId: string,
  tabela: string,
  colunas: string[],
  de: number
): Promise<Linhas> {
  const ordem = colunas.includes('id') ? 'id' : colunas[0];
  const { data, error } = await supabase
    .from(tabela)
    .select(colunas.map((c) => `"${c}"`).join(','))
    .eq('tenant_id', tenantId)
    .order(ordem, { ascending: true })
    .range(de, de + PAGINA - 1);
  if (error) {
    throw new Error(error.message);
  }
  return (data ?? []) as Linhas;
}

// Entrega o CSV da tabela em pedaços (cabeçalho + uma página por vez). A página seguinte já é pedida enquanto a atual
// é compactada, e nada fica guardado depois de compactado: a memória gasta é uma página, não a tabela inteira.
async function* partesDaTabela(
  supabase: ReturnType<typeof clienteServico>,
  tenantId: string,
  tabela: string,
  colunas: string[],
  primeira: Linhas,
  contar: (n: number) => void
): AsyncGenerator<string> {
  yield cabecalhoCsv(colunas);
  let pagina = primeira;
  for (let de = 0; ; de += PAGINA) {
    contar(pagina.length);
    const proxima =
      pagina.length === PAGINA ? lerPagina(supabase, tenantId, tabela, colunas, de + PAGINA) : null;
    proxima?.catch(() => undefined); // se a compactação falhar antes de esperar a página, não vira erro solto
    yield linhasCsv(colunas, pagina);
    if (!proxima) {
      return;
    }
    pagina = await proxima;
    if (pagina.length === 0) {
      return;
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

    // O arquivo leva todas as tabelas de todas as fazendas: só administrador baixa (perfil de cobrança não basta).
    const supabase = clienteServico();
    const quem = await usuarioDaRequisicao(req);
    const { data: cadastro } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', quem?.id ?? '00000000-0000-0000-0000-000000000000')
      .maybeSingle();
    if (
      !['ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'].includes(String(cadastro?.role ?? '').toUpperCase())
    ) {
      return respostaJson(
        { error: 'Apenas um administrador da conta pode baixar todos os dados.' },
        403
      );
    }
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
    // ZIP montado em fluxo: cada tabela é compactada à medida que é lida e só o resultado compactado fica na memória.
    const pedacos: Uint8Array[] = [];
    let tamanhoDoZip = 0;
    const falhaDoZip: { erro: Error | null } = { erro: null };
    const zip = new Zip((erro, pedaco) => {
      if (erro) {
        falhaDoZip.erro = erro;
        return;
      }
      pedacos.push(pedaco);
      tamanhoDoZip += pedaco.length;
    });
    const novoArquivo = (nome: string) => new ZipDeflate(nome, { level: 6 });
    const adicionarTexto = (nome: string, texto: string) => {
      const entrada = novoArquivo(nome);
      zip.add(entrada);
      entrada.push(strToU8(texto), true);
    };
    const resumo: ResumoTabela[] = [];
    adicionarTexto(
      'empresa.csv',
      montarCsv(
        ['id', 'nome', 'document', 'email', 'plano', 'status', 'valid_until', 'created_at'],
        [empresa as Record<string, unknown>]
      )
    );

    const itens = catalogo as Array<{ tabela: string; colunas: string[] }>;
    // A maioria das tabelas cabe numa página: pedir a primeira página das próximas já em paralelo mantém a velocidade
    // de antes sem juntar tudo na memória (no máximo ADIANTADAS páginas de espera).
    const primeiras = new Map<number, Promise<Linhas>>();
    const pedirPrimeira = (i: number) => {
      if (i < itens.length && !primeiras.has(i)) {
        const p = lerPagina(supabase, tenantId, itens[i].tabela, itens[i].colunas, 0);
        p.catch(() => undefined); // o erro aparece quando a tabela chegar a sua vez
        primeiras.set(i, p);
      }
    };
    for (let i = 0; i < itens.length; i++) {
      for (let k = 0; k <= ADIANTADAS; k++) {
        pedirPrimeira(i + k);
      }
      const item = itens[i];
      let lidas = 0;
      try {
        const primeira = await (primeiras.get(i) as Promise<Linhas>);
        primeiras.delete(i);
        if (primeira.length === 0) {
          resumo.push({ tabela: item.tabela, linhas: 0 });
          continue;
        }
        await gravarArquivoEmFluxo(
          zip,
          novoArquivo,
          nomeDoCsv(item.tabela),
          strToU8,
          partesDaTabela(supabase, tenantId, item.tabela, item.colunas, primeira, (n) => {
            lidas += n;
          })
        );
        resumo.push({ tabela: item.tabela, linhas: lidas });
      } catch (e) {
        console.error('Exportação: tabela não lida por inteiro', item.tabela, e);
        resumo.push({
          tabela: item.tabela,
          linhas: lidas,
          erro: lidas > 0 ? 'leitura incompleta' : 'não foi possível ler',
        });
      }
      if (tamanhoDoZip > LIMITE_DO_ZIP_BYTES) {
        return respostaJson(
          {
            error:
              'Os dados da empresa são grandes demais para uma exportação única. Fale com o suporte para receber por partes.',
          },
          413
        );
      }
    }
    resumo.sort((a, b) => a.tabela.localeCompare(b.tabela));

    adicionarTexto('manifesto.csv', manifestoCsv(resumo));
    adicionarTexto('LEIA-ME.txt', textoLeiaMe(String(empresa.nome ?? ''), agora, resumo));
    zip.end();
    if (falhaDoZip.erro) {
      throw falhaDoZip.erro;
    }
    const arquivoZip = new Blob(pedacos, { type: 'application/zip' });

    const caminho = `${tenantId}/dados-${carimboDeArquivo(agora)}.zip`;
    const envio = await supabase.storage
      .from('exports')
      .upload(caminho, arquivoZip, { contentType: 'application/zip', upsert: false });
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
    const usuario = quem;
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
      tamanho_bytes: arquivoZip.size,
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
