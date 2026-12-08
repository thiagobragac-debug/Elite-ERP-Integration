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
  /** Preenchidos pelo acerto da venda: quando há acerto, o valor que vale é o líquido. */
  acerto_data?: string | null;
  valor_liquido?: number | string | null;
}

/** Valor do romaneio: o líquido do acerto quando existe, senão a estimativa do embarque. */
export const valorDoRomaneio = (
  r: Pick<RomaneioKpiRow, 'valor_estimado' | 'acerto_data' | 'valor_liquido'>
) => (r.acerto_data ? num(r.valor_liquido) : num(r.valor_estimado));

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
      .reduce((s, r) => s + valorDoRomaneio(r), 0),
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

// ── Validações de documentos do embarque ─────────────────────────────────────

const soDigitos = (v: string) => v.replace(/\D/g, '');

/** Placa brasileira: padrão antigo (ABC1234) ou Mercosul (ABC1D23). Aceita hífen/espaço. */
export function placaValida(placa: string): boolean {
  const p = placa.toUpperCase().replace(/[\s-]/g, '');
  return /^[A-Z]{3}\d{4}$/.test(p) || /^[A-Z]{3}\d[A-Z]\d{2}$/.test(p);
}

function digitoVerificador(base: string, pesos: number[]): number {
  const soma = base.split('').reduce((s, d, i) => s + Number(d) * pesos[i], 0);
  const resto = soma % 11;
  return resto < 2 ? 0 : 11 - resto;
}

export function cpfValido(valor: string): boolean {
  const d = soDigitos(valor);
  if (d.length !== 11 || /^(\d)\1{10}$/.test(d)) {
    return false;
  }
  const d1 = digitoVerificador(d.slice(0, 9), [10, 9, 8, 7, 6, 5, 4, 3, 2]);
  const d2 = digitoVerificador(d.slice(0, 10), [11, 10, 9, 8, 7, 6, 5, 4, 3, 2]);
  return d1 === Number(d[9]) && d2 === Number(d[10]);
}

export function cnpjValido(valor: string): boolean {
  const d = soDigitos(valor);
  if (d.length !== 14 || /^(\d)\1{13}$/.test(d)) {
    return false;
  }
  const d1 = digitoVerificador(d.slice(0, 12), [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]);
  const d2 = digitoVerificador(d.slice(0, 13), [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]);
  return d1 === Number(d[12]) && d2 === Number(d[13]);
}

/** CPF (11 dígitos) ou CNPJ (14) com dígitos verificadores corretos. */
export function cpfCnpjValido(valor: string): boolean {
  const d = soDigitos(valor);
  return d.length === 11 ? cpfValido(valor) : d.length === 14 ? cnpjValido(valor) : false;
}

/** GTA: 3 a 20 caracteres alfanuméricos (aceita ponto, hífen e barra do número impresso). */
export function gtaValida(gta: string): boolean {
  const g = gta.trim();
  return /^[A-Za-z0-9][A-Za-z0-9.\-/]{2,19}$/.test(g);
}

/** Dias inteiros entre uma data (YYYY-MM-DD ou ISO) e hoje; null se inválida. */
export function diasDesde(data?: string | null, hoje: Date = new Date()): number | null {
  if (!data) {
    return null;
  }
  const t = new Date(`${String(data).slice(0, 10)}T00:00:00`).getTime();
  if (Number.isNaN(t)) {
    return null;
  }
  const h = new Date(hoje.getFullYear(), hoje.getMonth(), hoje.getDate()).getTime();
  return Math.round((h - t) / 86400000);
}

/** Pesagem mais velha que isso gera alerta no embarque (peso define arrobas e valor). */
export const DIAS_PESAGEM_VELHA = 60;

/**
 * Quebra de peso do transporte, em % do peso embarcado (positiva = perdeu peso).
 * Retorna null quando falta um dos pesos. Ex.: 10.000 kg → 9.700 kg = 3,0%.
 */
export function quebraPesoPct(pesoEmbarqueKg: number, pesoChegadaKg: number): number | null {
  if (!(pesoEmbarqueKg > 0) || !(pesoChegadaKg > 0)) {
    return null;
  }
  return ((pesoEmbarqueKg - pesoChegadaKg) / pesoEmbarqueKg) * 100;
}

// ── Preço por categoria ──────────────────────────────────────────────────────

export const CATEGORIA_SEM_INFORMACAO = 'Sem categoria';

export const categoriaDoAnimal = (categoria?: string | null): string =>
  (categoria ?? '').trim() || CATEGORIA_SEM_INFORMACAO;

export interface LinhaPrecoCategoria {
  categoria: string;
  qtd: number;
  arrobas: number;
  preco: number;
  valor: number;
}

/**
 * Valor da carga quando cada categoria tem o seu preço por @ (boi, vaca e novilha não valem o mesmo).
 * `precos` é indexado pelo nome da categoria. `completo` só é verdadeiro quando TODA categoria
 * presente tem preço maior que zero. `precoMedio` é o preço ponderado pelas arrobas: é o que vai
 * no campo único de preço do romaneio, de modo que arrobas × preço médio = valor total.
 */
export function valorPorCategoria(
  animais: { categoria?: string | null; arrobas: number }[],
  precos: Record<string, string | number | undefined>
) {
  const grupos = new Map<string, { qtd: number; arrobas: number }>();
  for (const a of animais) {
    const k = categoriaDoAnimal(a.categoria);
    const g = grupos.get(k) ?? { qtd: 0, arrobas: 0 };
    g.qtd += 1;
    g.arrobas += num(a.arrobas);
    grupos.set(k, g);
  }
  const linhas: LinhaPrecoCategoria[] = [...grupos.entries()]
    .map(([categoria, g]) => {
      const preco = parseFloat(String(precos[categoria] ?? '').replace(',', '.')) || 0;
      return { categoria, qtd: g.qtd, arrobas: g.arrobas, preco, valor: g.arrobas * preco };
    })
    .sort((a, b) => b.qtd - a.qtd || a.categoria.localeCompare(b.categoria, 'pt-BR'));
  const valor = linhas.reduce((s, l) => s + l.valor, 0);
  const arrobas = linhas.reduce((s, l) => s + l.arrobas, 0);
  return {
    linhas,
    valor,
    arrobas,
    precoMedio: arrobas > 0 ? valor / arrobas : 0,
    completo: linhas.length > 0 && linhas.every((l) => l.preco > 0),
  };
}

/** Texto para as observações do romaneio (o servidor só guarda um preço médio). */
export const descricaoPrecosCategoria = (linhas: LinhaPrecoCategoria[]): string =>
  `Preço por categoria: ${linhas
    .map(
      (l) =>
        `${l.categoria} R$ ${l.preco.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}/@ (${l.qtd} cab.)`
    )
    .join('; ')}.`;
