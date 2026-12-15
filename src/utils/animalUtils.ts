/**
 * Utilitários de domínio da Bovinocultura (Tauze ERP)
 */

/**
 * Calcula a idade em meses a partir da data de nascimento.
 * @param dataNascimento - string no formato YYYY-MM-DD
 * @returns Idade em meses (number)
 */
export function calculateIdadeMeses(dataNascimento: string | null | undefined): number {
  if (!dataNascimento) {
    return 0;
  }
  const birthDate = new Date(dataNascimento);
  if (isNaN(birthDate.getTime())) {
    return 0;
  }

  return Math.floor((new Date().getTime() - birthDate.getTime()) / (1000 * 3600 * 24 * 30.44));
}

/**
 * Calcula a categoria zootécnica do animal (sexo, idade, peso, castração e partos).
 * Os limites podem ser sobrescritos pelas configurações da fazenda.
 *
 * Machos: Bezerro (≤12 m) → Garrote (12–24 m) → após 24 m: Touro (inteiro de
 *   reprodução), Boi Gordo (acima do peso de abate) ou Boi Magro. Antes, qualquer
 *   macho com mais de 36 meses virava "Boi Gordo" mesmo magro e sem distinguir touro.
 * Fêmeas: Bezerra (≤12 m) → Novilha → Vaca. Vaca é quem já pariu (eventos de parto
 *   registrados); sem parto registrado vale a regra legada de peso/idade, porque
 *   "nenhum parto lançado" não prova que nunca pariu.
 * Sem idade conhecida não se chuta categoria por peso: devolve 'N/I' (exceto peso
 *   acima do limite de abate/vaca, que já é suficiente).
 *
 * @param sexo - 'M' ou 'F'
 * @param pesoAtual - peso do animal em Kg
 * @param idadeMeses - idade do animal em meses (0 = desconhecida)
 * @param config - limites zootécnicos da fazenda (opcional)
 * @param ctx - castrado, nº de partos registrados e finalidade (opcional)
 */
export interface LimitesCategoria {
  pesoBoiGordo?: number;
  pesoVaca?: number;
  idadeVaca?: number;
}

export function calculateAnimalCategory(
  sexo: string,
  pesoAtual: number,
  idadeMeses: number,
  config?: LimitesCategoria,
  ctx?: { castrado?: boolean | null; partos?: number | null; finalidade?: string | null }
): string {
  const pesoBoiGordo = config?.pesoBoiGordo || 500;
  const pesoVaca = config?.pesoVaca || 450;
  const idadeVaca = config?.idadeVaca || 36;
  const idadeConhecida = idadeMeses > 0;

  if (sexo === 'M') {
    // Reprodutor inteiro vem ANTES da regra de peso: um touro de 700 kg não é boi gordo.
    if (
      idadeMeses > 24 &&
      !ctx?.castrado &&
      String(ctx?.finalidade || '')
        .toLowerCase()
        .startsWith('reprod')
    ) {
      return 'Touro';
    }
    if (pesoAtual > pesoBoiGordo && (idadeMeses > 12 || !idadeConhecida)) {
      return 'Boi Gordo';
    }
    if (!idadeConhecida) {
      return 'N/I';
    }
    if (idadeMeses <= 12) {
      return 'Bezerro';
    }
    if (idadeMeses <= 24) {
      return 'Garrote';
    }
    return 'Boi Magro';
  }

  if (sexo === 'F') {
    if ((ctx?.partos ?? 0) > 0) {
      return 'Vaca';
    }
    if (pesoAtual > pesoVaca || idadeMeses > idadeVaca) {
      return 'Vaca';
    }
    if (!idadeConhecida) {
      return 'N/I';
    }
    return idadeMeses <= 12 ? 'Bezerra' : 'Novilha';
  }
  return 'N/I';
}

/** Categorias que a regra automática pode produzir (para busca por categoria). */
export const CATEGORIAS_CALCULADAS = [
  'Bezerro',
  'Bezerra',
  'Garrote',
  'Novilha',
  'Vaca',
  'Touro',
  'Boi Gordo',
  'Boi Magro',
] as const;

/** minúsculas e sem acento — para comparar termo de busca com nome de categoria. */
export function normalizarTexto(s: unknown): string {
  return String(s ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .trim();
}

/**
 * Categoria que a TELA mostra para o animal: a gravada quando foi escolhida
 * manualmente (`categoria_manual`), senão a recalculada por sexo/idade/peso/
 * castração/partos. Única fonte para lista, exportação e busca.
 */
export function categoriaDoAnimal(
  item: any,
  peso: number,
  idadeMeses: number,
  /** Limites da fazenda (useParametrosPecuaria); sem eles valem os padrões do sistema. */
  limites?: LimitesCategoria
): string {
  if (item?.categoria_manual && item?.categoria) {
    return item.categoria as string;
  }
  const calc = calculateAnimalCategory(item?.sexo, peso, idadeMeses, limites, {
    castrado: item?.castrado,
    partos: item?.partos,
    finalidade: item?.finalidade,
  });
  return calc !== 'N/I' ? calc : (item?.categoria as string) || 'N/I';
}

/** Mesma conta da tela: peso/idade calculados na view, com fallback no cadastro. */
export function categoriaExibidaDaLinha(row: any, limites?: LimitesCategoria): string {
  const peso = Number(row?.computed_weight ?? (row?.peso_atual || row?.peso_inicial || 0));
  const idade = Number(row?.computed_age_months ?? calculateIdadeMeses(row?.data_nascimento));
  return categoriaDoAnimal(row, peso, idade, limites);
}

/** Status em caixa alta (o banco grava ATIVO; dados antigos podem ter "Ativo"). */
export function statusDoAnimal(status: unknown): string {
  return String(status ?? '')
    .trim()
    .toUpperCase();
}

/** Tipos de baixa aceitos por `rpc_baixar_animal` e o status em que o animal fica. */
export const TIPOS_BAIXA = [
  { id: 'MORTE', label: 'Morte', status: 'MORTO' },
  { id: 'DESCARTE', label: 'Descarte', status: 'DESCARTADO' },
  { id: 'ABATE_INTERNO', label: 'Abate interno (consumo na fazenda)', status: 'ABATIDO' },
  { id: 'ROUBO_EXTRAVIO', label: 'Roubo / extravio', status: 'EXTRAVIADO' },
] as const;

export type TipoBaixa = (typeof TIPOS_BAIXA)[number]['id'];

/** Limite do servidor por operação de baixa. */
export const MAX_BAIXA_POR_OPERACAO = 2000;

/** Só animais ATIVO ou em QUARENTENA podem receber baixa (o servidor recusa os demais). */
export function animalPodeReceberBaixa(status: unknown): boolean {
  const s = statusDoAnimal(status);
  return s === 'ATIVO' || s === 'QUARENTENA';
}

/** Status que significam que o animal saiu do rebanho (para filtro "Baixas"/saídas). */
export const STATUS_SAIDA_REBANHO = ['MORTO', 'DESCARTADO', 'EXTRAVIADO'] as const;

/**
 * Total para a paginação. O handler devolve o rebanho vivo (não o total do filtro):
 * numa página incompleta o total é exato (é a última página); numa página cheia, o
 * handler só sabe dizer que há ao menos esta página.
 */
export function totalParaPaginacao(
  totalHandler: number,
  page: number,
  pageSize: number,
  linhasNaPagina: number,
  /** Total exato do filtro vindo do handler (meta.filteredCount); quando existe, prevalece. */
  totalFiltrado?: number
): number {
  if (typeof totalFiltrado === 'number' && totalFiltrado >= 0) {
    return Math.max(totalFiltrado, (page - 1) * pageSize + linhasNaPagina);
  }
  if (linhasNaPagina < pageSize) {
    return (page - 1) * pageSize + linhasNaPagina;
  }
  return Math.max(totalHandler, page * pageSize);
}

/**
 * Calcula o Ganho Médio Diário (GMD) em kg/dia.
 * @param pesoInicial - peso base (kg)
 * @param pesoAtual - peso mais recente (kg)
 * @param dias - intervalo em dias entre as pesagens
 */
export function calculateGMD(pesoInicial: number, pesoAtual: number, dias: number): number {
  if (dias <= 0) {
    return 0;
  }
  // Perda de peso aparece como GMD NEGATIVO (rebanho emagrecendo na seca não pode virar "0" nem sumir).
  return Number(((pesoAtual - pesoInicial) / dias).toFixed(3));
}

/**
 * Projeta a data ou dias restantes para atingir o peso de abate.
 * @param pesoAtual - peso atual (kg)
 * @param pesoMeta - peso de abate desejado (kg)
 * @param gmdMedio - GMD histórico ou esperado (kg/dia)
 */
export function calculateDiasParaAbate(
  pesoAtual: number,
  pesoMeta: number,
  gmdMedio: number
): number {
  if (pesoAtual >= pesoMeta) {
    return 0;
  }
  if (gmdMedio <= 0) {
    return 999;
  } // Indefinido se não há ganho
  return Math.ceil((pesoMeta - pesoAtual) / gmdMedio);
}

/**
 * Retorna o cálculo do Custo por Arroba (@) Produzida
 * @param custoTotal - soma dos custos (nutrição, sanidade, reprodução)
 * @param pesoGanhoKg - total de kg ganhos no período
 * @param rendimentoCarcaca - Rendimento percentual da carcaça (ex: 50 para 50%). Padrão é 50.
 */
export function calculateCustoArrobaProduzida(
  custoTotal: number,
  pesoGanhoKg: number,
  rendimentoCarcaca: number = 50
): number {
  if (pesoGanhoKg <= 0) {
    return 0;
  }

  // Exemplo: se rendimento = 50%, multiplicador = 0.5. Arroba padrão = 15kg carcaça.
  // 1 Arroba (15kg) / 0.5 = 30kg de peso vivo para gerar 1 Arroba.
  const kgVivoPorArroba = 15 / (rendimentoCarcaca / 100);
  const arrobasPuxadas = pesoGanhoKg / kgVivoPorArroba;

  return Number((custoTotal / arrobasPuxadas).toFixed(2));
}

/** Status de quem ainda está no rebanho; é só entre eles que o brinco de manejo não se repete (por fazenda). */
export const STATUS_REBANHO_VIVO = ['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'] as const;

export function animalNoRebanho(status: unknown): boolean {
  return (STATUS_REBANHO_VIVO as readonly string[]).includes(statusDoAnimal(status));
}

/**
 * Complemento do brinco para animal que já saiu: o número volta a ser usado na safra seguinte, então
 * "#100" sozinho não diz mais qual animal é. Devolve '' para quem está no rebanho.
 */
export function complementoDoBrinco(a: {
  status?: unknown;
  data_nascimento?: string | null;
  baixa_data?: string | null;
}): string {
  if (animalNoRebanho(a.status)) {
    return '';
  }
  const partes: string[] = [];
  if (a.data_nascimento) {
    partes.push(`nasc. ${String(a.data_nascimento).slice(0, 4)}`);
  }
  if (a.baixa_data) {
    partes.push(`saiu em ${String(a.baixa_data).slice(0, 10).split('-').reverse().join('/')}`);
  }
  return partes.join(' · ');
}

/** Traduz os erros de índice único do cadastro de animais; devolve null se for outro erro. */
export function mensagemBrincoRepetido(mensagem: string | null | undefined): string | null {
  const m = String(mensagem ?? '');
  if (m.includes('ux_animais_tenant_rfid')) {
    return 'Já existe outro animal com este brinco eletrônico (RFID). Confira o número do chip.';
  }
  if (m.includes('ux_animais_brinco_rebanho_vivo') || m.includes('ux_animais_tenant_brinco')) {
    return 'Já existe um animal vivo com este brinco nesta fazenda. O número só fica livre quando o animal sai do rebanho.';
  }
  return null;
}
