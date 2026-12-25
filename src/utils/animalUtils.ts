import { KG_POR_ARROBA } from '../constants/livestock';
/**
 * Utilitários de domínio da Bovinocultura (Tauze ERP)
 */
import {
  CATEGORIAS_POR_ESPECIE,
  nomeDaCategoria,
  regrasDoAnimal,
  temAbate,
  tiposDaEspecie,
  usaMetasDoGado,
  type PapelNoRebanho,
} from '../constants/especies';

/**
 * Calcula a idade em meses a partir da data de nascimento.
 * @param dataNascimento - string no formato YYYY-MM-DD
 * @returns Idade em meses (number)
 */
export function calculateIdadeMeses(dataNascimento: string | null | undefined): number {
  if (!dataNascimento) {
    return 0;
  }
  // REB-40: diferença de calendário (mês a mês) com a data lida no fuso local; antes dividia por 30,44
  // e 'AAAA-MM-DD' virava o dia anterior à noite (UTC).
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(dataNascimento));
  const birthDate = m
    ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
    : new Date(dataNascimento);
  if (isNaN(birthDate.getTime())) {
    return 0;
  }
  const hoje = new Date();
  let meses =
    (hoje.getFullYear() - birthDate.getFullYear()) * 12 + (hoje.getMonth() - birthDate.getMonth());
  if (hoje.getDate() < birthDate.getDate()) {
    meses -= 1;
  }
  return Math.max(0, meses);
}

/**
 * Calcula a categoria zootécnica do animal (sexo, idade, castração, partos e, no macho adulto, peso).
 * Regra do PCT-20 (REB-11); os limites podem ser sobrescritos pelas configurações da fazenda.
 * Nomes e idades abaixo são os dos bovinos: cada espécie tem os seus em constants/especies.ts.
 *
 * Fêmea: com parto registrado → Vaca; sem parto, acima de `idadeVaca` (padrão 36 meses) → Vaca;
 *   até 12 meses → Bezerra; senão Novilha. O peso NÃO conta: novilha gorda de 14 meses continua novilha.
 * Macho: até 12 meses → Bezerro; de 12 a 24 meses → Garrote (inteiro) ou Novilho (castrado); acima de
 *   24 meses: inteiro de reprodução → Touro; os demais → Boi Gordo (peso ≥ `pesoBoiGordo`) ou Boi Magro.
 *   O macho inteiro que não é de reprodução sai como boi pelo mesmo critério de peso, e a lista mostra
 *   "(inteiro)" ao lado (ver `inteiroDeCorte`).
 * Sem idade conhecida não se chuta categoria por peso (devolve 'N/I'), exceto macho com peso de boi
 *   gordo e fêmea com parto registrado.
 *
 * @param sexo - 'M' ou 'F'
 * @param pesoAtual - peso do animal em Kg
 * @param idadeMeses - idade do animal em meses (0 = desconhecida)
 * @param config - limites zootécnicos da fazenda (opcional)
 * @param ctx - castrado, nº de partos registrados, finalidade e espécie (opcional)
 */
export interface LimitesCategoria {
  pesoBoiGordo?: number;
  /** Sem uso na regra desde o PCT-20 (vaca é quem pariu ou passou da idade); mantido por compatibilidade. */
  pesoVaca?: number;
  idadeVaca?: number;
}

export function calculateAnimalCategory(
  sexo: string,
  pesoAtual: number,
  idadeMeses: number,
  config?: LimitesCategoria,
  ctx?: {
    castrado?: boolean | null;
    partos?: number | null;
    finalidade?: string | null;
    especieId?: string | null;
    tipoId?: string | null;
  }
): string {
  // burro, mula e jumento têm o mesmo nome em qualquer idade
  const tipo = tiposDaEspecie(ctx?.especieId).find((t) => t.id === ctx?.tipoId);
  const doTipo = sexo === 'M' ? tipo?.categoriaMacho : sexo === 'F' ? tipo?.categoriaFemea : null;
  if (doTipo) {
    return doTipo;
  }
  const papel = papelDoAnimal(sexo, pesoAtual, idadeMeses, config, ctx);
  return (papel && nomeDaCategoria(papel, ctx?.especieId)) || 'N/I';
}

/** Papel no rebanho (igual a fn_categoria_animal); null quando não dá para saber. */
function papelDoAnimal(
  sexo: string,
  pesoAtual: number,
  idadeMeses: number,
  config: LimitesCategoria | undefined,
  ctx: Parameters<typeof calculateAnimalCategory>[4]
): PapelNoRebanho | null {
  const regra = regrasDoAnimal(ctx?.especieId);
  if (!regra) {
    return null;
  }
  const daFazenda = usaMetasDoGado(ctx?.especieId) ? config : undefined;
  const pesoTerminado = temAbate(ctx?.especieId)
    ? daFazenda?.pesoBoiGordo || regra.pesoTerminadoKg
    : Infinity;
  const idadeMatriz = daFazenda?.idadeVaca || regra.matrizIdadeMeses;
  const idadeConhecida = idadeMeses > 0;

  if (sexo === 'M') {
    if (!idadeConhecida) {
      return pesoAtual >= pesoTerminado ? 'terminado' : null;
    }
    if (idadeMeses <= regra.criaMaxMeses) {
      return 'cria_macho';
    }
    if (idadeMeses <= regra.jovemMaxMeses) {
      return ctx?.castrado ? 'jovem_castrado' : 'jovem_inteiro';
    }
    // Reprodutor inteiro vem ANTES da regra de peso: um touro de 700 kg não é boi gordo.
    if (!ctx?.castrado && ehFinalidadeReproducao(ctx?.finalidade)) {
      return 'reprodutor';
    }
    return pesoAtual >= pesoTerminado ? 'terminado' : 'magro';
  }

  if (sexo === 'F') {
    if ((ctx?.partos ?? 0) > 0) {
      return 'matriz';
    }
    if (!idadeConhecida) {
      return null;
    }
    if (idadeMeses > idadeMatriz) {
      return 'matriz';
    }
    return idadeMeses <= regra.criaMaxMeses ? 'cria_femea' : 'jovem_femea';
  }
  return null;
}

/**
 * V-18: fêmea acima da idade de vaca sem parto registrado. Pela idade viraria "Vaca", mas pode ser novilha que
 * ainda não pariu ou vaca que pariu antes de entrar no sistema: só quem cadastra sabe.
 */
export function femeaAdultaSemParto(
  sexo: string,
  idadeMeses: number,
  partos: number | null | undefined,
  config?: LimitesCategoria,
  especieId?: string | null
): boolean {
  const limite =
    (usaMetasDoGado(especieId) && config?.idadeVaca) || regrasDoAnimal(especieId)?.matrizIdadeMeses;
  if (!regrasDoAnimal(especieId)?.matrizSoComParto) {
    return false;
  }
  return sexo === 'F' && (partos ?? 0) === 0 && !!limite && idadeMeses > limite;
}

function ehFinalidadeReproducao(finalidade: unknown): boolean {
  return String(finalidade || '')
    .toLowerCase()
    .startsWith('reprod');
}

/** Macho inteiro acima de 24 meses que a regra chama de boi (não é de reprodução): a lista marca "(inteiro)". */
export function inteiroDeCorte(
  item: {
    sexo?: string | null;
    castrado?: boolean | null;
    finalidade?: string | null;
    especie_id?: string | null;
  } | null,
  categoria: string,
  idadeMeses: number
): boolean {
  return (
    item?.sexo === 'M' &&
    !item.castrado &&
    idadeMeses > (regrasDoAnimal(item.especie_id)?.jovemMaxMeses ?? Infinity) &&
    (categoria === nomeDaCategoria('terminado', item.especie_id) ||
      categoria === nomeDaCategoria('magro', item.especie_id)) &&
    !ehFinalidadeReproducao(item.finalidade)
  );
}

/** Faixa etária (era) usada em declaração de rebanho, GTA e conversa com comprador. */
export type EraAnimal = '0-12' | '13-24' | '25-36' | '+36';
export const ERAS_ANIMAL: { id: EraAnimal; label: string }[] = [
  { id: '0-12', label: '0 a 12 meses' },
  { id: '13-24', label: '13 a 24 meses' },
  { id: '25-36', label: '25 a 36 meses' },
  { id: '+36', label: 'Acima de 36 meses' },
];

/** Era pelo tempo de vida em meses; sem idade conhecida devolve null (a lista agrupa por sexo à parte). */
export function eraDoAnimal(idadeMeses: number): EraAnimal | null {
  if (!(idadeMeses > 0)) {
    return null;
  }
  if (idadeMeses <= 12) {
    return '0-12';
  }
  if (idadeMeses <= 24) {
    return '13-24';
  }
  if (idadeMeses <= 36) {
    return '25-36';
  }
  return '+36';
}

export function rotuloEra(era: EraAnimal | null): string {
  return ERAS_ANIMAL.find((e) => e.id === era)?.label ?? 'Sem idade';
}

/** Categorias que a regra automática pode produzir (para busca por categoria). */
export const CATEGORIAS_CALCULADAS: string[] = Object.values(CATEGORIAS_POR_ESPECIE)
  .flat()
  .filter((c) => c.papel !== 'adulto')
  .map((c) => c.nome);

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
    especieId: item?.especie_id,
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

/**
 * Tipos de baixa aceitos por `rpc_baixar_animal` e o status em que o animal fica.
 * "Descarte" não é baixa (PCT-20/REB-12): é a marca `finalidade = 'Descarte'` (rpc_marcar_descarte); o animal
 * segue no rebanho até ser vendido ou abatido. Registros antigos com status DESCARTADO continuam legíveis.
 */
export const TIPOS_BAIXA = [
  { id: 'MORTE', label: 'Morte', status: 'MORTO' },
  { id: 'ABATE_INTERNO', label: 'Abate interno (consumo na fazenda)', status: 'ABATIDO' },
  { id: 'ROUBO_EXTRAVIO', label: 'Roubo / extravio', status: 'EXTRAVIADO' },
  { id: 'DOACAO', label: 'Doação', status: 'VENDIDO' },
] as const;

export const CAUSAS_MORTE = [
  'Doença / enfermidade',
  'Acidente',
  'Picada de cobra',
  'Raio',
  'Intoxicação',
  'Problema no parto',
  'Timpanismo',
  'Predador',
  'Causa desconhecida',
];

export type TipoBaixa = (typeof TIPOS_BAIXA)[number]['id'];

/** Baixas manuais que `rpc_estornar_baixa` desfaz (venda e abate de romaneio se desfazem pelo romaneio). */
export function baixaManualEstornavel(a: {
  status?: unknown;
  baixa_tipo?: string | null;
  romaneio_id?: string | null;
}): boolean {
  if (a.romaneio_id) {
    return false;
  }
  const s = statusDoAnimal(a.status);
  const t = String(a.baixa_tipo ?? '');
  return (
    (s === 'MORTO' && t === 'MORTE') ||
    (s === 'EXTRAVIADO' && t === 'ROUBO_EXTRAVIO') ||
    (s === 'ABATIDO' && t === 'ABATE_INTERNO') ||
    (s === 'VENDIDO' && t === 'DOACAO')
  );
}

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
  const kgVivoPorArroba = KG_POR_ARROBA / (rendimentoCarcaca / 100);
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

/** Idade resumida a partir da data de nascimento: "8m", "2a", "2a 3m"; "—" sem data. */
export function calcAge(birthDate: string | null): string {
  if (!birthDate) {
    return '—';
  }
  const diff = Date.now() - new Date(birthDate).getTime();
  const months = Math.floor(diff / (1000 * 60 * 60 * 24 * 30.44));
  if (months < 12) {
    return `${months}m`;
  }
  const years = Math.floor(months / 12);
  const rem = months % 12;
  return rem > 0 ? `${years}a ${rem}m` : `${years}a`;
}

export const statusRotulo = (status: unknown): string =>
  statusDoAnimal(status).replace(/_/g, ' ') || 'N/I';
