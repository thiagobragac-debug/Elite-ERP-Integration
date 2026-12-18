import { supabase } from './supabase';
import { registrarMovimentacoes } from './movimentacaoEstoque';

/** Marca gravada em cada entrada de saldo inicial (o servidor normaliza para ESTOQUE_INICIAL). */
export const MOTIVO_SALDO_INICIAL = 'Estoque inicial';
export const ORIGEM_SALDO_INICIAL = 'Estoque inicial (implantação)';

export interface LinhaSaldo {
  /** Chave só da tela. */
  chave: string;
  produto: string;
  deposito: string;
  quantidade: string;
  custo: string;
  /** Só usada quando o produto ainda não existe. */
  unidade: string;
}

export interface ProdutoConhecido {
  id: string;
  nome: string;
  unidade?: string | null;
  controla_lote?: boolean | null;
  is_storable?: boolean | null;
  tipo?: string | null;
}

export interface DepositoConhecido {
  id: string;
  nome: string;
}

export interface LinhaValidada {
  chave: string;
  erro: string | null;
  /** Produto já cadastrado (ou null quando será criado agora). */
  produtoId: string | null;
  nomeProduto: string;
  unidade: string;
  depositoId: string | null;
  quantidade: number;
  custo: number;
}

export const UNIDADE_PADRAO = 'un';

/** Minúsculas, sem acento e com espaços compactados: "Milho  Grão" casa com "milho grao". */
export const normalizarNome = (s: string): string =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();

/** Aceita "1.234,56", "1234,56", "12,5" e "12.5". Vazio ou ilegível vira NaN. */
export const lerNumero = (v: string): number => {
  const t = String(v ?? '')
    .trim()
    .replace(/\s/g, '')
    .replace(/^R\$/i, '');
  if (!t) {
    return NaN;
  }
  const temVirgula = t.includes(',');
  const milhar = /^\d{1,3}(\.\d{3})+$/.test(t);
  const normal = temVirgula || milhar ? t.replace(/\./g, '').replace(',', '.') : t;
  if (!/^-?\d+(\.\d+)?$/.test(normal)) {
    return NaN;
  }
  return Number(normal);
};

let contador = 0;
export const novaChave = () => `l${Date.now().toString(36)}${(contador++).toString(36)}`;

export const linhaVazia = (): LinhaSaldo => ({
  chave: novaChave(),
  produto: '',
  deposito: '',
  quantidade: '',
  custo: '',
  unidade: '',
});

export const linhaEstaVazia = (l: LinhaSaldo) =>
  !l.produto.trim() && !l.deposito.trim() && !l.quantidade.trim() && !l.custo.trim();

/**
 * Lê o texto colado ou o CSV: produto;deposito;quantidade;custo[;unidade].
 * Separa por ponto e vírgula ou tabulação (planilha); sem eles, tenta a vírgula.
 * A primeira linha é ignorada quando parece cabeçalho.
 */
export function lerTextoDeSaldo(texto: string): LinhaSaldo[] {
  const linhas = String(texto ?? '')
    .replace(/^\uFEFF/, '')
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);
  const saida: LinhaSaldo[] = [];
  linhas.forEach((linha, i) => {
    const sep = linha.includes(';') ? ';' : linha.includes('\t') ? '\t' : ',';
    const c = linha.split(sep).map((x) => x.trim().replace(/^"|"$/g, '').trim());
    if (i === 0 && /^produto|^insumo|^item/i.test(normalizarNome(c[0] ?? ''))) {
      return;
    }
    saida.push({
      chave: novaChave(),
      produto: c[0] ?? '',
      deposito: c[1] ?? '',
      quantidade: c[2] ?? '',
      custo: c[3] ?? '',
      unidade: c[4] ?? '',
    });
  });
  return saida;
}

export const MODELO_CSV =
  'produto;deposito;quantidade;custo;unidade\nZZ Milho grão;Galpão principal;1500;1,35;kg\n';

interface ContextoValidacao {
  produtos: ProdutoConhecido[];
  depositos: DepositoConhecido[];
  /** Produtos que já têm entrada de saldo inicial (um segundo lançamento duplicaria o estoque). */
  produtosComSaldoInicial: Set<string>;
  data: string;
  hoje: string;
}

/** Valida linha a linha (as vazias são ignoradas) e resolve produto e depósito. */
export function validarLinhas(linhas: LinhaSaldo[], ctx: ContextoValidacao): LinhaValidada[] {
  const porNome = new Map(ctx.produtos.map((p) => [normalizarNome(p.nome), p]));
  const depPorNome = new Map(ctx.depositos.map((d) => [normalizarNome(d.nome), d]));
  const vistos = new Map<string, number>();
  let dataErro: string | null = null;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(ctx.data)) {
    dataErro = 'Informe a data do saldo.';
  } else if (ctx.data > ctx.hoje) {
    dataErro = 'A data do saldo não pode ser no futuro.';
  }

  return linhas
    .filter((l) => !linhaEstaVazia(l))
    .map((l, idx) => {
      const nome = l.produto.trim();
      const quantidade = lerNumero(l.quantidade);
      const custo = lerNumero(l.custo);
      const existente = porNome.get(normalizarNome(nome));
      const dep = depPorNome.get(normalizarNome(l.deposito));
      const base: LinhaValidada = {
        chave: l.chave,
        erro: null,
        produtoId: existente?.id ?? null,
        nomeProduto: existente?.nome ?? nome,
        unidade: l.unidade.trim() || existente?.unidade || UNIDADE_PADRAO,
        depositoId: dep?.id ?? null,
        quantidade,
        custo,
      };
      const erro = (() => {
        if (dataErro) {
          return dataErro;
        }
        if (!nome) {
          return 'Informe o produto.';
        }
        if (existente && existente.is_storable === false) {
          return 'Este item é um serviço e não tem estoque.';
        }
        if (existente?.controla_lote) {
          return 'Este item controla lote e validade: lance o saldo pela tela de Movimentações.';
        }
        if (existente && ctx.produtosComSaldoInicial.has(existente.id)) {
          return 'Este produto já tem saldo inicial lançado. Para corrigir, use o Inventário.';
        }
        if (!l.deposito.trim()) {
          return 'Informe o depósito.';
        }
        if (!dep) {
          return 'Depósito não encontrado nesta fazenda. Cadastre-o ou escolha um da lista.';
        }
        if (!Number.isFinite(quantidade) || quantidade <= 0) {
          return 'A quantidade precisa ser maior que zero.';
        }
        // O custo zero entraria diluindo o custo médio; o cadastro de insumo já exige valor.
        if (!Number.isFinite(custo) || custo <= 0) {
          return 'Informe o custo unitário (maior que zero): o saldo entra por esse valor.';
        }
        const chaveDup = `${normalizarNome(nome)}|${dep.id}`;
        const antes = vistos.get(chaveDup);
        if (antes !== undefined) {
          return `Repetido: este produto já aparece neste depósito na linha ${antes}.`;
        }
        vistos.set(chaveDup, idx + 1);
        return null;
      })();
      return { ...base, erro };
    });
}

/** Mesmo produto novo em dois depósitos: cria um só produto. */
export function produtosNovos(linhas: LinhaValidada[]): { nome: string; unidade: string }[] {
  const mapa = new Map<string, { nome: string; unidade: string }>();
  for (const l of linhas) {
    if (!l.produtoId && !mapa.has(normalizarNome(l.nomeProduto))) {
      mapa.set(normalizarNome(l.nomeProduto), { nome: l.nomeProduto, unidade: l.unidade });
    }
  }
  return [...mapa.values()];
}

export function montarPayloadsSaldo(
  linhas: LinhaValidada[],
  idsNovos: Map<string, string>,
  ctx: { data: string; tenantId: string; fazendaId: string }
) {
  return linhas.map((l) => ({
    tenant_id: ctx.tenantId,
    fazenda_id: ctx.fazendaId,
    produto_id: l.produtoId ?? idsNovos.get(normalizarNome(l.nomeProduto)),
    deposito_id: l.depositoId,
    tipo: 'ENTRADA',
    quantidade: l.quantidade,
    custo_unitario: l.custo,
    data_movimentacao: ctx.data,
    origem_destino: ORIGEM_SALDO_INICIAL,
    motivo: MOTIVO_SALDO_INICIAL,
    responsavel: 'Sistema',
    lote: null,
    data_validade: null,
  }));
}

/**
 * Grava o saldo inicial: cria os produtos que faltam e lança TODAS as entradas numa única
 * transação (registrar_movimentacoes_estoque). Se o lançamento falhar, os produtos criados agora
 * são desativados (o razão é imutável; nada é apagado nele).
 */
export async function gravarSaldoInicial(
  linhas: LinhaValidada[],
  ctx: { data: string; tenantId: string; fazendaId: string }
): Promise<{ lancadas: number; criados: number }> {
  const novos = produtosNovos(linhas);
  const idsNovos = new Map<string, string>();
  if (novos.length > 0) {
    const { data, error } = await supabase
      .from('produtos')
      .insert(
        novos.map((n) => ({
          tenant_id: ctx.tenantId,
          fazenda_id: ctx.fazendaId,
          nome: n.nome.toUpperCase(),
          unidade: n.unidade,
          tipo: 'produto',
          is_storable: true,
          is_purchasable: true,
          is_sellable: false,
          is_active: true,
          estoque_atual: 0,
          custo_medio: 0,
          custo_padrao: 0,
          estoque_minimo: 0,
          controla_lote: false,
        }))
      )
      .select('id, nome');
    if (error) {
      throw error;
    }
    (data ?? []).forEach((p: { id: string; nome: string }) =>
      idsNovos.set(normalizarNome(p.nome), p.id)
    );
  }
  try {
    await registrarMovimentacoes(montarPayloadsSaldo(linhas, idsNovos, ctx));
  } catch (e) {
    if (idsNovos.size > 0) {
      await supabase
        .from('produtos')
        .update({ deleted_at: new Date().toISOString() })
        .in('id', [...idsNovos.values()])
        .eq('tenant_id', ctx.tenantId);
    }
    throw e;
  }
  return { lancadas: linhas.length, criados: novos.length };
}
