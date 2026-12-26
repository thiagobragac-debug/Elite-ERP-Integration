/**
 * Lógica pura do trabalho de curral (PCT-31, REB-34/REB-35): tipo de pesagem, peso em jejum,
 * apartação por faixa de peso, agrupamento de remanejamentos e resumo por operação.
 * Sem tela e sem banco: a tela e o executor (lib/sessaoCurral) só chamam estas funções.
 */
import { quantia } from './format';
import { concordar } from '../lib/concordar';
import { computeGmd } from './zootecnia';
import { erroDaDose } from './dose';

// ─── REB-34: tipo da pesagem e jejum ─────────────────────────────────────────

export type TipoPesagem = 'ENTRADA' | 'ROTINA' | 'DESMAMA' | 'SOBREANO' | 'SAIDA';
export const TIPOS_PESAGEM: { value: TipoPesagem; label: string }[] = [
  { value: 'ROTINA', label: 'Rotina' },
  { value: 'ENTRADA', label: 'Entrada' },
  { value: 'DESMAMA', label: 'Desmama' },
  { value: 'SOBREANO', label: 'Sobreano' },
  { value: 'SAIDA', label: 'Saída' },
];

const QUEBRA_JEJUM_PADRAO_PCT = 4;

const arred = (n: number, casas = 3) => Math.round(n * 10 ** casas) / 10 ** casas;

/** Peso cheio → equivalente em jejum: peso × (1 − quebra/100). Peso já em jejum não muda. */
export function pesoEquivalenteJejum(
  peso: number,
  emJejum: boolean,
  quebraPct: number = QUEBRA_JEJUM_PADRAO_PCT
): number {
  if (emJejum) {
    return peso;
  }
  const q = Number.isFinite(quebraPct) ? Math.min(Math.max(quebraPct, 0), 50) : 0;
  return peso * (1 - q / 100);
}

interface ParPesagens {
  pesoAtual: number;
  jejumAtual: boolean;
  pesoAnterior: number;
  jejumAnterior: boolean;
}

/**
 * Quando o par mistura jejum e cheio, converte o peso CHEIO para o equivalente em jejum e avisa que
 * o GMD ficou "ajustado". Par homogêneo (os dois cheios ou os dois em jejum) não muda.
 */
export function ajustarParaJejum(
  par: ParPesagens,
  quebraPct: number = QUEBRA_JEJUM_PADRAO_PCT
): { pesoAtual: number; pesoAnterior: number; ajustado: boolean } {
  const mistura = par.jejumAtual !== par.jejumAnterior;
  if (!mistura) {
    return { pesoAtual: par.pesoAtual, pesoAnterior: par.pesoAnterior, ajustado: false };
  }
  return {
    pesoAtual: pesoEquivalenteJejum(par.pesoAtual, par.jejumAtual, quebraPct),
    pesoAnterior: pesoEquivalenteJejum(par.pesoAnterior, par.jejumAnterior, quebraPct),
    ajustado: true,
  };
}

/** GMD do par já com a conversão de jejum; `ajustado` indica que houve conversão. */
export function gmdDoPar(
  par: ParPesagens & { dataAtual: string; dataAnterior: string | null | undefined },
  quebraPct: number = QUEBRA_JEJUM_PADRAO_PCT,
  minDias?: number
): { gmd: number | null; ajustado: boolean } {
  const adj = ajustarParaJejum(par, quebraPct);
  const gmd =
    minDias === undefined
      ? computeGmd(adj.pesoAtual, par.dataAtual, adj.pesoAnterior, par.dataAnterior)
      : computeGmd(adj.pesoAtual, par.dataAtual, adj.pesoAnterior, par.dataAnterior, minDias);
  return { gmd: gmd === null ? null : arred(gmd, 6), ajustado: adj.ajustado && gmd !== null };
}

/** Texto do selo "ajustado" (tooltip) do GMD. */
export function textoGmdAjustado(quebraPct: number): string {
  return `GMD ajustado: o par de pesagens mistura peso cheio e peso em jejum. O peso cheio foi convertido para o equivalente em jejum (menos ${String(quebraPct).replace('.', ',')}%).`;
}

// ─── REB-35: apartação por faixa de peso ─────────────────────────────────────

export const MAX_FAIXAS_APARTACAO = 4;

export interface FaixaApartacao {
  /** Peso mínimo (inclusive), em kg; vazio = sem mínimo. */
  min: string;
  /** Peso máximo (exclusivo), em kg; vazio = sem máximo. */
  max: string;
  /** Lote de destino. */
  loteId: string;
}

const numOuNull = (v: string): number | null => {
  const t = String(v ?? '')
    .trim()
    .replace(',', '.');
  if (t === '') {
    return null;
  }
  const n = Number(t);
  return Number.isFinite(n) ? n : null;
};

/** Faixa utilizável: tem lote e ao menos um limite; `min < max` quando os dois existem. */
export function faixaValida(f: FaixaApartacao): boolean {
  if (!f.loteId) {
    return false;
  }
  const min = numOuNull(f.min);
  const max = numOuNull(f.max);
  if (min === null && max === null) {
    return false;
  }
  if (min !== null && max !== null && !(min < max)) {
    return false;
  }
  return true;
}

/** Lote de destino do peso: a primeira faixa válida que contém o peso (min ≤ peso < max). */
export function destinoPorFaixa(peso: number, faixas: FaixaApartacao[]): string | null {
  if (!Number.isFinite(peso) || peso <= 0) {
    return null;
  }
  for (const f of faixas.slice(0, MAX_FAIXAS_APARTACAO)) {
    if (!faixaValida(f)) {
      continue;
    }
    const min = numOuNull(f.min);
    const max = numOuNull(f.max);
    if ((min === null || peso >= min) && (max === null || peso < max)) {
      return f.loteId;
    }
  }
  return null;
}

/** Descrição curta da faixa para a tela ("< 330", "330 – 380", "≥ 380"). */
export function rotuloFaixa(f: FaixaApartacao): string {
  const min = numOuNull(f.min);
  const max = numOuNull(f.max);
  if (min !== null && max !== null) {
    return `${quantia(min)} – ${quantia(max)} kg`;
  }
  if (min !== null) {
    return `≥ ${quantia(min)} kg`;
  }
  if (max !== null) {
    return `< ${quantia(max)} kg`;
  }
  return '';
}

/** Faixas que se sobrepõem (a primeira vence): devolve os pares, para a tela avisar. */
export function faixasSobrepostas(faixas: FaixaApartacao[]): [number, number][] {
  const out: [number, number][] = [];
  const v = faixas.map((f, i) => ({ f, i })).filter(({ f }) => faixaValida(f));
  for (let a = 0; a < v.length; a++) {
    for (let b = a + 1; b < v.length; b++) {
      const aMin = numOuNull(v[a].f.min) ?? -Infinity;
      const aMax = numOuNull(v[a].f.max) ?? Infinity;
      const bMin = numOuNull(v[b].f.min) ?? -Infinity;
      const bMax = numOuNull(v[b].f.max) ?? Infinity;
      if (aMin < bMax && bMin < aMax) {
        out.push([v[a].i, v[b].i]);
      }
    }
  }
  return out;
}

interface AnimalParaRemanejar {
  animalId: string;
  /** Lote em que o animal está agora (null = sem lote). */
  loteOrigemId: string | null;
  /** Lote escolhido (faixa ou troca manual); null = fica onde está. */
  loteDestinoId: string | null;
}

export interface GrupoRemanejamento {
  /** null = animais sem lote (associar em vez de remanejar). */
  origemLoteId: string | null;
  destinoLoteId: string;
  animalIds: string[];
}

/**
 * Remanejamentos agrupados por (origem, destino), em ordem estável: o servidor recebe uma chamada
 * por grupo. Quem já está no lote de destino (ou não tem destino) não entra.
 */
export function agruparRemanejamentos(animais: AnimalParaRemanejar[]): GrupoRemanejamento[] {
  const mapa = new Map<string, GrupoRemanejamento>();
  for (const a of animais) {
    if (!a.loteDestinoId || a.loteDestinoId === a.loteOrigemId) {
      continue;
    }
    const k = `${a.loteOrigemId ?? '∅'}→${a.loteDestinoId}`;
    const g = mapa.get(k) ?? {
      origemLoteId: a.loteOrigemId,
      destinoLoteId: a.loteDestinoId,
      animalIds: [],
    };
    g.animalIds.push(a.animalId);
    mapa.set(k, g);
  }
  return [...mapa.values()].sort(
    (x, y) =>
      String(x.destinoLoteId).localeCompare(String(y.destinoLoteId)) ||
      String(x.origemLoteId ?? '').localeCompare(String(y.origemLoteId ?? ''))
  );
}

// ─── REB-35: resumo por operação ─────────────────────────────────────────────

/** Ordem em que a sessão de curral grava (a desmama vem depois da pesagem que ela usa). */
const ORDEM_OPERACOES = ['PESAGENS', 'SANITARIO', 'CASTRACAO', 'DESMAMA', 'REMANEJAMENTO'] as const;
type ChaveOperacao = (typeof ORDEM_OPERACOES)[number];

const ROTULO_OPERACAO: Record<ChaveOperacao, string> = {
  PESAGENS: 'Pesagens',
  SANITARIO: 'Manejo sanitário',
  CASTRACAO: 'Castração',
  DESMAMA: 'Desmama',
  REMANEJAMENTO: 'Apartação (remanejamento)',
};

/**
 * feito = gravado no servidor; fila = guardado no aparelho, vai quando houver sinal;
 * recusado = o servidor recusou (nada gravado); pendente = não saiu (rede/sessão) e NÃO foi para a
 * fila: precisa ser refeito; pulado = nada a fazer nesta sessão.
 */
type StatusOperacao = 'feito' | 'fila' | 'recusado' | 'pendente' | 'pulado';

export interface ResultadoOperacao {
  chave: ChaveOperacao;
  status: StatusOperacao;
  /** Quantos animais/itens a operação cobria. */
  total: number;
  /** Quantos entraram (gravados ou na fila). */
  entrou: number;
  mensagem?: string;
}

export interface ResumoSessao {
  operacoes: ResultadoOperacao[];
  entrou: number;
  pendentes: number;
  /** Tudo saiu (gravado ou na fila): a tela pode fechar. */
  completo: boolean;
}

/** Soma o resultado por operação, na ordem de gravação; operações puladas não contam. */
export function resumirOperacoes(resultados: ResultadoOperacao[]): ResumoSessao {
  const operacoes = ORDEM_OPERACOES.map((c) => resultados.find((r) => r.chave === c)).filter(
    (r): r is ResultadoOperacao => !!r && r.status !== 'pulado'
  );
  const entrou = operacoes.reduce((t, o) => t + o.entrou, 0);
  const pendentes = operacoes.reduce((t, o) => t + Math.max(o.total - o.entrou, 0), 0);
  return {
    operacoes,
    entrou,
    pendentes,
    completo: operacoes.every((o) => o.status === 'feito' || o.status === 'fila'),
  };
}

/** Frase para a linha do resumo ("12 de 12 gravadas", "ficou pendente: ..."). */
export function textoOperacao(o: ResultadoOperacao): string {
  const rot = ROTULO_OPERACAO[o.chave];
  switch (o.status) {
    case 'feito':
      return concordar(`${rot}: ${o.entrou} de ${o.total} gravado(s).`);
    case 'fila':
      return concordar(
        `${rot}: ${o.entrou} de ${o.total} guardado(s) no aparelho; seguem quando o sinal voltar.`
      );
    case 'recusado':
      return `${rot}: recusado pelo servidor${o.mensagem ? ` (${o.mensagem})` : ''}. Nada foi gravado nesta operação.`;
    case 'pendente':
      return `${rot}: ficou pendente${o.mensagem ? ` (${o.mensagem})` : ''}. Refaça quando houver sinal.`;
    default:
      return `${rot}: nada a fazer.`;
  }
}

// ─── REB-35: manejo sanitário único para todos ───────────────────────────────

export interface SanitarioSessao {
  ativo: boolean;
  tipo: string;
  titulo: string;
  produto_id: string;
  produto: string;
  dose: string;
  via_aplicacao: string;
  local_aplicacao: string;
  carencia_dias: string;
  lote_produto: string;
  validade_produto: string;
}

export const SANITARIO_VAZIO: SanitarioSessao = {
  ativo: false,
  tipo: 'vacina',
  titulo: '',
  produto_id: '',
  produto: '',
  dose: '',
  via_aplicacao: 'IM',
  local_aplicacao: '',
  carencia_dias: '0',
  lote_produto: '',
  validade_produto: '',
};

/** Mesmas exigências do Manejo Rápido (título, produto do estoque, dose com número, frasco válido). */
export function erroSanitario(
  s: SanitarioSessao,
  dataManejo: string,
  unidadeEstoque?: string | null
): string | null {
  if (!s.ativo) {
    return null;
  }
  if (!s.titulo.trim()) {
    return 'Manejo sanitário: informe o título/descrição.';
  }
  if (!s.produto_id) {
    return 'Manejo sanitário: selecione o produto do estoque.';
  }
  const dose = erroDaDose(s.dose, unidadeEstoque);
  if (dose) {
    return `Manejo sanitário: ${dose}`;
  }
  if (s.validade_produto && s.validade_produto < dataManejo) {
    return 'Manejo sanitário: frasco vencido (a validade é anterior à data do manejo).';
  }
  return null;
}

/**
 * Mesmo manejo salvo de novo (a segunda fazenda falhou, a resposta se perdeu) sai com o MESMO client_uuid:
 * o servidor pula o que já gravou, em vez de aplicar e baixar o produto outra vez. `mapa` vive enquanto a
 * tela estiver aberta e é limpo quando tudo entra.
 */
export function comUuidEstavel<T extends object>(
  itens: T[],
  fazendaId: string,
  mapa: Map<string, string>
): (T & { client_uuid: string })[] {
  return itens.map((i) => {
    const conteudo = `${fazendaId}|${JSON.stringify(i)}`;
    const uuid = mapa.get(conteudo) ?? crypto.randomUUID();
    mapa.set(conteudo, uuid);
    return { ...i, client_uuid: uuid };
  });
}

export interface ItemSanitarioMontado {
  animal_id?: string;
  animal_ids?: string[];
  tipo: string;
  titulo: string;
  data_manejo: string;
  produto: string;
  produto_id: string;
  dose: string | null;
  via_aplicacao: string | null;
  local_aplicacao: string | null;
  carencia_abate_dias: number;
  lote_produto?: string;
  validade_produto?: string;
  observacao: string;
  status: string;
}

/**
 * Um item por fazenda; vários animais da mesma fazenda viram UMA linha de sanidade (SAN-13) e um
 * só movimento de estoque.
 */
export function montarItensSanitarios(
  s: SanitarioSessao,
  animais: { id: string; fazenda_id?: string | null }[],
  dataManejo: string,
  fazendaPadrao: string
): { fazendaId: string; itens: ItemSanitarioMontado[] }[] {
  const porFazenda = new Map<string, string[]>();
  for (const a of animais) {
    const f = a.fazenda_id || fazendaPadrao;
    porFazenda.set(f, [...(porFazenda.get(f) ?? []), a.id]);
  }
  const base = {
    tipo: s.tipo,
    titulo: s.titulo.trim(),
    data_manejo: dataManejo,
    produto: s.produto,
    produto_id: s.produto_id,
    dose: s.dose || null,
    via_aplicacao: s.via_aplicacao || null,
    local_aplicacao: s.local_aplicacao || null,
    carencia_abate_dias: parseInt(s.carencia_dias, 10) || 0,
    lote_produto: s.lote_produto.trim() || undefined,
    validade_produto: s.validade_produto || undefined,
    observacao: 'Sessão de curral',
    status: 'REALIZADO',
  };
  return [...porFazenda.entries()].map(([fazendaId, ids]) => ({
    fazendaId,
    itens: ids.length > 1 ? [{ ...base, animal_ids: ids }] : [{ ...base, animal_id: ids[0] }],
  }));
}

// ─── REB-34/35: conferência da sessão antes de gravar ────────────────────────

/** ECC válido: inteiro de 1 a 5 (vazio = não informado). */
export const eccValido = (v?: string | null): boolean => /^[1-5]$/.test(String(v ?? '').trim());

interface LinhaConferenciaSessao {
  brinco: string;
  ecc?: string | null;
  desmamar?: boolean;
  data_nascimento?: string | null;
  fazenda_id?: string | null;
}

/** Primeiro problema da sessão (ou null): ECC, faixas incompletas, sanitário e desmama. */
export function validarSessaoCurral(p: {
  linhas: LinhaConferenciaSessao[];
  pesados: { fazenda_id?: string | null }[];
  faixas: FaixaApartacao[];
  sanitario: SanitarioSessao;
  data: string;
  fazendaPadrao: string;
}): string | null {
  const eccRuim = p.linhas.find((r) => String(r.ecc ?? '').trim() !== '' && !eccValido(r.ecc));
  if (eccRuim) {
    return `ECC deve ser um número de 1 a 5 (animal #${eccRuim.brinco}).`;
  }
  const incompleta = p.faixas.findIndex(
    (f) => (f.min.trim() !== '' || f.max.trim() !== '' || f.loteId) && !faixaValida(f)
  );
  if (incompleta >= 0) {
    return `Faixa de apartação ${incompleta + 1} incompleta: informe o lote e ao menos um limite (mínimo menor que o máximo).`;
  }
  const erroSan = erroSanitario(p.sanitario, p.data);
  if (erroSan) {
    return erroSan;
  }
  const desmamar = p.linhas.filter((r) => r.desmamar);
  if (desmamar.some((r) => !r.data_nascimento)) {
    return 'Animal sem data de nascimento não pode ser desmamado: informe no cadastro.';
  }
  const fazendas = new Set(desmamar.map((r) => r.fazenda_id || p.fazendaPadrao || ''));
  if (desmamar.length > 0 && (fazendas.size > 1 || fazendas.has(''))) {
    return 'Desmame uma fazenda por vez (os animais marcados são de fazendas diferentes ou sem fazenda).';
  }
  if (p.sanitario.ativo && p.pesados.some((r) => !(r.fazenda_id || p.fazendaPadrao))) {
    return 'Manejo sanitário: há animal sem fazenda. Escolha uma fazenda ativa.';
  }
  return null;
}
