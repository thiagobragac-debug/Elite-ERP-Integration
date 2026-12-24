import { supabase } from './supabase';
import { registrarMovimentacoes } from './movimentacaoEstoque';

/** Marca gravada em cada entrada de saldo inicial (o servidor normaliza para ESTOQUE_INICIAL). */
const MOTIVO_SALDO_INICIAL = 'Estoque inicial';
const ORIGEM_SALDO_INICIAL = 'Estoque inicial (implantação)';

export interface LinhaSaldo {
  /** Chave só da tela. */
  chave: string;
  produto: string;
  deposito: string;
  quantidade: string;
  custo: string;
  /** Só usada quando o produto ainda não existe. */
  unidade: string;
  /** Obrigatórios para itens que controlam lote; num produto novo, o lote liga o controle. */
  lote?: string;
  validade?: string;
}

export interface ProdutoConhecido {
  id: string;
  nome: string;
  unidade?: string | null;
  controla_lote?: boolean | null;
  is_storable?: boolean | null;
  tipo?: string | null;
}

interface DepositoConhecido {
  id: string;
  nome: string;
}

interface LinhaValidada {
  chave: string;
  erro: string | null;
  /** Produto já cadastrado (ou null quando será criado agora). */
  produtoId: string | null;
  nomeProduto: string;
  unidade: string;
  depositoId: string | null;
  quantidade: number;
  custo: number;
  lote: string | null;
  validade: string | null;
}

/** Aceita AAAA-MM-DD ou DD/MM/AAAA; vazio = sem validade; ilegível = undefined. */
const lerData = (v: string | undefined): string | null | undefined => {
  const t = String(v ?? '').trim();
  if (!t) {
    return null;
  }
  const br = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(t);
  const iso = br ? `${br[3]}-${br[2]}-${br[1]}` : t;
  const d = new Date(`${iso}T00:00:00Z`);
  return /^\d{4}-\d{2}-\d{2}$/.test(iso) &&
    !Number.isNaN(d.getTime()) &&
    d.toISOString().startsWith(iso)
    ? iso
    : undefined;
};

/** Chave de duplicidade do saldo inicial: produto, depósito e lote. */
export const chaveSaldo = (produto: string, deposito: string, lote?: string | null) =>
  `${produto}|${deposito}|${normalizarNome(lote ?? '')}`;

const UNIDADE_PADRAO = 'un';

/** Minúsculas, sem acento e com espaços compactados: "Milho  Grão" casa com "milho grao". */
export const normalizarNome = (s: string): string =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();

/** Aceita "1.234,56", "1234,56", "12,5", "12.5" e "0.500" (meio, não quinhentos). Vazio ou ilegível vira NaN. */
export const lerNumero = (v: string): number => {
  const t = String(v ?? '')
    .trim()
    .replace(/\s/g, '')
    .replace(/^R\$/i, '');
  if (!t) {
    return NaN;
  }
  const temVirgula = t.includes(',');
  const milhar = /^[1-9]\d{0,2}(\.\d{3})+$/.test(t);
  const normal = temVirgula || milhar ? t.replace(/\./g, '').replace(',', '.') : t;
  if (!/^-?\d+(\.\d+)?$/.test(normal)) {
    return NaN;
  }
  return Number(normal);
};

let contador = 0;
const novaChave = () => `l${Date.now().toString(36)}${(contador++).toString(36)}`;

export const linhaVazia = (): LinhaSaldo => ({
  chave: novaChave(),
  produto: '',
  deposito: '',
  quantidade: '',
  custo: '',
  unidade: '',
  lote: '',
  validade: '',
});

export const linhaEstaVazia = (l: LinhaSaldo) =>
  !l.produto.trim() && !l.deposito.trim() && !l.quantidade.trim() && !l.custo.trim();

/**
 * Lê o texto colado ou o CSV: produto;deposito;quantidade;custo[;unidade;lote;validade].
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
      lote: c[5] ?? '',
      validade: c[6] ?? '',
    });
  });
  return saida;
}

export const MODELO_CSV =
  'produto;deposito;quantidade;custo;unidade;lote;validade\nMilho grão;Galpão principal;1500;1,35;kg;;\nVacina aftosa;Galpão principal;10;4,50;dose;L123;31/12/2027\n';

interface ContextoValidacao {
  produtos: ProdutoConhecido[];
  depositos: DepositoConhecido[];
  /** Chaves (chaveSaldo) já lançadas: repetir duplicaria o estoque daquele depósito e lote. */
  saldosLancados: Set<string>;
  data: string;
  hoje: string;
}

/** Valida linha a linha (as vazias são ignoradas) e resolve produto e depósito. */
export function validarLinhas(linhas: LinhaSaldo[], ctx: ContextoValidacao): LinhaValidada[] {
  const porNome = new Map(ctx.produtos.map((p) => [normalizarNome(p.nome), p]));
  const depPorNome = new Map(ctx.depositos.map((d) => [normalizarNome(d.nome), d]));
  // dois cadastros com o mesmo nome: o saldo cairia num deles sem a pessoa saber qual
  const contar = (nomes: string[]) =>
    nomes.reduce((m, n) => m.set(n, (m.get(n) ?? 0) + 1), new Map<string, number>());
  const vezesProduto = contar(ctx.produtos.map((p) => normalizarNome(p.nome)));
  const vezesDeposito = contar(ctx.depositos.map((d) => normalizarNome(d.nome)));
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
        lote: l.lote?.trim() || null,
        validade: lerData(l.validade) ?? null,
      };
      const erro = (() => {
        if (dataErro) {
          return dataErro;
        }
        if (!nome) {
          return 'Informe o produto.';
        }
        if ((vezesProduto.get(normalizarNome(nome)) ?? 0) > 1) {
          return 'Há mais de um produto com este nome no cadastro. Renomeie um deles antes de lançar.';
        }
        if (existente && existente.is_storable === false) {
          return 'Este item é um serviço e não tem estoque.';
        }
        if (lerData(l.validade) === undefined) {
          return 'Validade inválida: use DD/MM/AAAA.';
        }
        if (base.validade && base.validade < ctx.hoje) {
          return 'Lote vencido: tire a linha daqui e descarte o produto.';
        }
        if (existente?.controla_lote && (!base.lote || !base.validade)) {
          return 'Este item controla lote: informe o lote e a validade.';
        }
        if (existente && !existente.controla_lote && base.lote) {
          return 'Este produto não controla lote: deixe o lote em branco.';
        }
        if (!l.deposito.trim()) {
          return 'Informe o depósito.';
        }
        if (!dep) {
          return 'Depósito não encontrado nesta fazenda. Cadastre-o ou escolha um da lista.';
        }
        if ((vezesDeposito.get(normalizarNome(l.deposito)) ?? 0) > 1) {
          return 'Há mais de um depósito com este nome. Renomeie um deles antes de lançar.';
        }
        if (!Number.isFinite(quantidade) || quantidade <= 0) {
          return 'A quantidade precisa ser maior que zero.';
        }
        // O custo zero entraria diluindo o custo médio; o cadastro de insumo já exige valor.
        if (!Number.isFinite(custo) || custo <= 0) {
          return 'Informe o custo unitário (maior que zero): o saldo entra por esse valor.';
        }
        if (existente && ctx.saldosLancados.has(chaveSaldo(existente.id, dep.id, base.lote))) {
          return 'O saldo inicial deste produto já foi lançado neste depósito. Para corrigir, use o Inventário.';
        }
        const chaveDup = chaveSaldo(normalizarNome(nome), dep.id, base.lote);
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
export function produtosNovos(
  linhas: LinhaValidada[]
): { nome: string; unidade: string; controlaLote: boolean }[] {
  const mapa = new Map<string, { nome: string; unidade: string; controlaLote: boolean }>();
  for (const l of linhas) {
    if (!l.produtoId && !mapa.has(normalizarNome(l.nomeProduto))) {
      mapa.set(normalizarNome(l.nomeProduto), {
        nome: l.nomeProduto,
        unidade: l.unidade,
        controlaLote: linhas.some(
          (x) => !!x.lote && normalizarNome(x.nomeProduto) === normalizarNome(l.nomeProduto)
        ),
      });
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
    lote: l.lote,
    data_validade: l.validade,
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
          controla_lote: n.controlaLote,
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
