/**
 * Helpers do romaneio de embarque (PDF, painel de detalhes e KPIs).
 */

export interface ComposicaoItem {
  categoria: string;
  raca: string;
  qtd: number;
  peso_medio: number;
  peso_total: number;
}

type Lancamento = Record<string, unknown>;

const num = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};

/**
 * Normaliza `romaneios.composicao_carga` para itens agregados por categoria+raça.
 * Aceita o formato atual (já agregado: qtd/peso_medio) e o formato antigo
 * (um item por animal: peso_kg/peso_atual). Retorna [] se não houver composição
 * utilizável — quem chama decide o fallback ("Misto / Não especificado").
 */
export function normalizarComposicao(raw: unknown): ComposicaoItem[] {
  if (!Array.isArray(raw) || raw.length === 0) {
    return [];
  }

  const agregados = new Map<string, ComposicaoItem>();

  for (const bruto of raw as Lancamento[]) {
    if (!bruto || typeof bruto !== 'object') {
      continue;
    }
    const categoria = String(bruto.categoria ?? 'Sem categoria');
    const raca = String(bruto.raca ?? 'Não informada');
    const jaAgregado = bruto.qtd !== undefined;
    const qtd = jaAgregado ? num(bruto.qtd) : 1;
    if (qtd <= 0) {
      continue;
    }
    const pesoTotal = jaAgregado
      ? num(bruto.peso_total) || num(bruto.peso_medio) * qtd
      : num(bruto.peso_kg ?? bruto.peso_atual ?? bruto.peso);

    const chave = `${categoria}|${raca}`;
    const atual = agregados.get(chave);
    if (atual) {
      atual.qtd += qtd;
      atual.peso_total += pesoTotal;
    } else {
      agregados.set(chave, { categoria, raca, qtd, peso_medio: 0, peso_total: pesoTotal });
    }
  }

  return Array.from(agregados.values())
    .map((i) => ({ ...i, peso_medio: i.qtd > 0 ? i.peso_total / i.qtd : 0 }))
    .sort((a, b) => b.qtd - a.qtd);
}

/** 'YYYY-MM-DD' (coluna date) -> 'DD/MM/AAAA' sem deslocar por fuso horário. */
export function formatarDataBR(data: string | null | undefined): string {
  if (!data) {
    return '—';
  }
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(data);
  if (m) {
    return `${m[3]}/${m[2]}/${m[1]}`;
  }
  const d = new Date(data);
  return Number.isNaN(d.getTime()) ? data : d.toLocaleDateString('pt-BR');
}

export const TIPO_DESTINO_LABEL: Record<string, string> = {
  ABATE: 'Abate (frigorífico)',
  VENDA: 'Venda (animal vivo)',
  TRANSFERENCIA: 'Transferência',
};

interface RomaneioKpiRow {
  status: string;
  animais_qtd: number | string | null;
  valor_estimado: number | string | null;
  tipo_destino?: string | null;
}

/**
 * KPIs da listagem. Romaneio cancelado não conta em nada; "despachados" são os
 * que já saíram da fazenda (Em Trânsito/Concluído); transferência entre fazendas
 * do grupo não é faturamento.
 */
export function calcularKpisRomaneios(lista: RomaneioKpiRow[]) {
  const ativos = lista.filter((r) => r.status !== 'Cancelado');
  const despachados = ativos.filter((r) => r.status === 'Em Trânsito' || r.status === 'Concluído');
  return {
    totalCount: ativos.length,
    totalAnimals: despachados.reduce((s, r) => s + num(r.animais_qtd), 0),
    totalValue: ativos
      .filter((r) => r.tipo_destino !== 'TRANSFERENCIA')
      .reduce((s, r) => s + num(r.valor_estimado), 0),
    pendentesCount: ativos.filter((r) => r.status === 'Pendente').length,
  };
}

/** Capacidade padrão (cabeças) por tipo de veículo, sobrescrevível em Configurações. */
export const CAPACIDADE_VEICULO_PADRAO: Record<string, number> = {
  TRUCK: 18,
  CARRETA: 25,
  BITREM: 32,
  RODOTREM: 45,
};
