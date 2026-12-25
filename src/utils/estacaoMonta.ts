/**
 * Indicadores da estação de monta, somados a partir de UMA linha por matriz exposta
 * (RPC `estacao_monta_fatos`). O denominador é sempre a vaca EXPOSTA: toda fêmea colocada em
 * reprodução na estação, vista ou não em cobertura.
 */

import { RELACAO_TOURO_VACA_PADRAO } from '../constants/livestock';

interface Inseminacao {
  id: string;
  data: string;
  touro: string | null;
  partida: string | null;
  tecnico: string | null;
}

/** O que aconteceu com uma matriz exposta na estação. */
export interface FatoMatriz {
  id: string;
  animal_id: string;
  brinco: string;
  raca: string | null;
  categoria: string | null;
  lote_id: string | null;
  lote: string | null;
  data_entrada: string;
  data_saida: string | null;
  motivo_saida: string | null;
  origem: string;
  status_animal: string | null;
  baixa_data: string | null;
  partos_antes: number;
  ultimo_parto_antes: string | null;
  /** Só quando a data é real (a estimada de animal comprado não serve para idade). */
  data_nascimento: string | null;
  inseminacoes: Inseminacao[];
  ultima_cobertura: string | null;
  toque: 'Prenha' | 'Vazia' | null;
  toque_data: string | null;
  /** Último toque positivo da estação, mesmo que a prenhez tenha se perdido depois. */
  toque_prenha_data: string | null;
  concepcao: string | null;
  prenhez_evento_id: string | null;
  prenhez_tipo: 'IATF' | 'Monta' | null;
  prenhez_touro: string | null;
  prenhez_partida: string | null;
  prenhez_tecnico: string | null;
  parto_data: string | null;
  parto_resultado: string | null;
  crias_vivas: number | null;
  crias_mortas: number | null;
  crias_desmamadas: number;
  crias_mortas_ate_desmama: number;
  crias_ao_pe: number;
  crias_desmamadas_com_peso: number;
  kg_desmamado: number;
  kg_ajustado_205: number;
}

export interface TouroEstacao {
  id: string;
  animal_id: string | null;
  identificacao: string;
  lote_id: string | null;
  lote: string | null;
  data_entrada: string;
  data_saida: string | null;
}

interface PeriodoEstacao {
  data_inicio: string;
  data_fim: string;
}

/** Um ciclo estral: quem saiu por venda ou morte antes disso não teve chance de emprenhar. */
const DIAS_MINIMOS_EXPOSICAO = 21;
/** Sem toque até aqui depois do fim da estação, a matriz entra na lista de falhadas. */
const DIAS_TOQUE_FINAL = 60;
/** Antes disso a IATF ainda pode estar esperando diagnóstico e não conta como falha. */
const DIAS_AGUARDA_DIAGNOSTICO_IA = 60;
/** Gestação mais longa plausível; passou disso sem parto, a prenhez se perdeu. */
const DIAS_GESTACAO_LIMITE = 310;

export type SituacaoMatriz =
  | 'FORA'
  | 'PARIDA'
  | 'ABORTOU'
  | 'PRENHA'
  | 'VAZIA'
  | 'FALHADA'
  | 'SEM_TOQUE';

export const ROTULO_SITUACAO: Record<SituacaoMatriz, string> = {
  FORA: 'Saiu antes de 21 dias',
  PARIDA: 'Pariu',
  ABORTOU: 'Abortou',
  PRENHA: 'Prenha',
  VAZIA: 'Vazia no último toque',
  FALHADA: 'Falhada',
  SEM_TOQUE: 'Sem toque',
};

const dia = (iso: string) => Date.UTC(+iso.slice(0, 4), +iso.slice(5, 7) - 1, +iso.slice(8, 10));
export const diasEntre = (de: string, ate: string) => Math.round((dia(ate) - dia(de)) / 86400000);

/** Último toque positivo, ou parto/aborto que prova a prenhez mesmo sem toque. */
function estaPrenhaNaEstacao(f: FatoMatriz): boolean {
  if (f.parto_data && f.parto_resultado !== 'Aborto') {
    return true;
  }
  return f.toque === 'Prenha' || (f.parto_resultado === 'Aborto' && !f.toque);
}

export function situacaoNaEstacao(
  f: FatoMatriz,
  estacao: PeriodoEstacao,
  hoje: string
): SituacaoMatriz {
  if (f.parto_data && f.parto_resultado !== 'Aborto') {
    return 'PARIDA';
  }
  if (estaPrenhaNaEstacao(f)) {
    return f.parto_resultado === 'Aborto' ? 'ABORTOU' : 'PRENHA';
  }
  const saida =
    f.data_saida && (f.motivo_saida === 'Venda' || f.motivo_saida === 'Morte')
      ? f.data_saida
      : f.baixa_data;
  if (saida && diasEntre(f.data_entrada, saida) < DIAS_MINIMOS_EXPOSICAO) {
    return 'FORA';
  }
  const depoisDoFim = diasEntre(estacao.data_fim, hoje);
  if (f.toque === 'Vazia') {
    // Durante a estação a vazia ainda está exposta ao repasse.
    return depoisDoFim > 0 ? 'FALHADA' : 'VAZIA';
  }
  return depoisDoFim > DIAS_TOQUE_FINAL ? 'FALHADA' : 'SEM_TOQUE';
}

export interface Razao {
  num: number;
  den: number;
  /** Percentual (ou valor médio); null quando ainda não há como calcular. */
  valor: number | null;
}

const pct = (num: number, den: number): Razao => ({
  num,
  den,
  valor: den > 0 ? (num / den) * 100 : null,
});
const media = (num: number, den: number): Razao => ({
  num,
  den,
  valor: den > 0 ? num / den : null,
});

interface ResumoEstacao {
  expostas: number;
  prenhas: number;
  prenhasIatf: number;
  prenhasTouro: number;
  falhadas: number;
  vazias: number;
  semToque: number;
  foraDoCalculo: number;
  abortos: number;
  partos: number;
  servico: Razao;
  concepcao: Razao;
  /** Concepção por ordem da inseminação na estação: 1ª, 2ª, 3ª ou mais. */
  concepcaoPorServico: Razao[];
  prenhez: Razao;
  perdaGestacional: Razao;
  natalidade: Razao;
  mortalidadeAteDesmama: Razao;
  desmama: Razao;
  kgPorExposta: Razao;
  kg205PorExposta: Razao;
  criasAoPe: number;
  desmamadasSemPeso: number;
  intervaloEntrePartosDias: Razao;
  idadePrimeiroParto: { media: number; mediana: number; amostra: number } | null;
}

const mediana = (v: number[]) => {
  const s = [...v].sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
};

interface IaAvaliada extends Inseminacao {
  ordem: number;
  prenhe: boolean;
  matriz: FatoMatriz;
}

/** Inseminações que já têm resposta (toque, parto, nova IA ou prazo do diagnóstico vencido). */
function inseminacoesAvaliadas(fatos: FatoMatriz[], hoje: string): IaAvaliada[] {
  const out: IaAvaliada[] = [];
  for (const f of fatos) {
    f.inseminacoes.forEach((ia, i) => {
      const prenhe = f.prenhez_evento_id === ia.id;
      const ultima = i === f.inseminacoes.length - 1;
      const respondida = prenhe || !ultima || !!f.toque || !!f.parto_data;
      if (respondida || diasEntre(ia.data, hoje) > DIAS_AGUARDA_DIAGNOSTICO_IA) {
        out.push({ ...ia, ordem: i + 1, prenhe, matriz: f });
      }
    });
  }
  return out;
}

export function resumoEstacao(
  todas: FatoMatriz[],
  estacao: PeriodoEstacao,
  hoje: string,
  gestacaoLimite = DIAS_GESTACAO_LIMITE
): ResumoEstacao {
  const comSituacao = todas.map((f) => ({ f, s: situacaoNaEstacao(f, estacao, hoje) }));
  const validas = comSituacao.filter((x) => x.s !== 'FORA');
  const fatos = validas.map((x) => x.f);
  const expostas = fatos.length;
  const conta = (s: SituacaoMatriz) => validas.filter((x) => x.s === s).length;
  const soma = (g: (f: FatoMatriz) => number | null) =>
    fatos.reduce((t, f) => t + (Number(g(f)) || 0), 0);

  const prenhas = fatos.filter(estaPrenhaNaEstacao);
  const ias = inseminacoesAvaliadas(fatos, hoje);

  // Perda: diagnosticada prenha (ou que abortou) e que nem pariu nem está mais em gestação.
  // Prenha vendida viva não é perda: sai da conta.
  const diagnosticadas = fatos.filter((f) => f.toque_prenha_data || f.parto_data);
  let perdas = 0;
  let baseperda = 0;
  for (const f of diagnosticadas) {
    const pariu = f.parto_data && f.parto_resultado !== 'Aborto';
    const abortou = f.parto_resultado === 'Aborto' || (f.toque === 'Vazia' && !pariu);
    const vencida = !pariu && !!f.concepcao && diasEntre(f.concepcao, hoje) > gestacaoLimite;
    const noRebanho = ['ATIVO', 'QUARENTENA', ''].includes(
      String(f.status_animal ?? '').toUpperCase()
    );
    if (!pariu && !abortou && !noRebanho) {
      continue;
    }
    baseperda += 1;
    if (abortou || vencida) {
      perdas += 1;
    }
  }

  const partos = conta('PARIDA');
  const vivas = soma((f) => f.crias_vivas);
  const desmamadas = soma((f) => f.crias_desmamadas);
  const comPeso = soma((f) => f.crias_desmamadas_com_peso);
  // Antes dos primeiros partos e das primeiras desmamas, 0% seria uma conta errada, não um resultado.
  const diasDesdeInicio = diasEntre(estacao.data_inicio, hoje);
  const temPartos = partos > 0 || diasDesdeInicio > gestacaoLimite;
  const temDesmama = desmamadas > 0 || diasDesdeInicio > gestacaoLimite + 240;
  const seJa = (ja: boolean, r: Razao): Razao => (ja ? r : { ...r, valor: null });

  const iep = fatos
    .filter((f) => f.parto_data && f.parto_resultado !== 'Aborto' && f.ultimo_parto_antes)
    .map((f) => diasEntre(f.ultimo_parto_antes!, f.parto_data!));
  const primeiro = fatos
    .filter(
      (f) =>
        ordemDeParto(f) === 'Novilha' &&
        f.data_nascimento &&
        f.parto_data &&
        f.parto_resultado !== 'Aborto'
    )
    .map((f) => diasEntre(f.data_nascimento!, f.parto_data!) / 30.4375);

  const porServico = [1, 2, 3].map((n) => {
    const lista = ias.filter((i) => (n === 3 ? i.ordem >= 3 : i.ordem === n));
    return pct(lista.filter((i) => i.prenhe).length, lista.length);
  });

  return {
    expostas,
    prenhas: prenhas.length,
    prenhasIatf: prenhas.filter((f) => f.prenhez_tipo === 'IATF').length,
    prenhasTouro: prenhas.filter((f) => f.prenhez_tipo !== 'IATF').length,
    falhadas: conta('FALHADA'),
    vazias: conta('VAZIA'),
    semToque: conta('SEM_TOQUE'),
    foraDoCalculo: comSituacao.length - expostas,
    abortos: fatos.filter((f) => f.parto_resultado === 'Aborto').length,
    partos,
    servico: pct(fatos.filter((f) => f.inseminacoes.length > 0).length, expostas),
    concepcao: pct(ias.filter((i) => i.prenhe).length, ias.length),
    concepcaoPorServico: porServico,
    prenhez: pct(prenhas.length, expostas),
    perdaGestacional: pct(perdas, baseperda),
    natalidade: seJa(temPartos, pct(vivas, expostas)),
    mortalidadeAteDesmama: pct(
      soma((f) => f.crias_mortas_ate_desmama),
      vivas
    ),
    desmama: seJa(temDesmama, pct(desmamadas, expostas)),
    kgPorExposta: seJa(
      comPeso > 0,
      media(
        soma((f) => f.kg_desmamado),
        expostas
      )
    ),
    kg205PorExposta: seJa(
      comPeso > 0,
      media(
        soma((f) => f.kg_ajustado_205),
        expostas
      )
    ),
    criasAoPe: soma((f) => f.crias_ao_pe),
    desmamadasSemPeso: desmamadas - comPeso,
    intervaloEntrePartosDias: media(
      iep.reduce((a, b) => a + b, 0),
      iep.length
    ),
    idadePrimeiroParto: primeiro.length
      ? {
          media: primeiro.reduce((a, b) => a + b, 0) / primeiro.length,
          mediana: mediana(primeiro),
          amostra: primeiro.length,
        }
      : null,
  };
}

/** Novilha, primípara ou multípara ao entrar na estação, pelos partos lançados. */
export function ordemDeParto(f: FatoMatriz): string {
  if (f.partos_antes >= 2) {
    return 'Multípara';
  }
  if (f.partos_antes === 1) {
    return 'Primípara';
  }
  const matriz = /^(vaca|b[uú]fala)/i.exec(f.categoria ?? '')?.[1];
  return matriz ? `${matriz} sem parto lançado` : 'Novilha';
}

interface LinhaQuebra {
  grupo: string;
  expostas: number;
  prenhez: Razao;
  natalidade: Razao;
  desmama: Razao;
  kgPorExposta: Razao;
}

export function quebraPorGrupo(
  todas: FatoMatriz[],
  estacao: PeriodoEstacao,
  hoje: string,
  chave: (f: FatoMatriz) => string,
  gestacaoLimite?: number
): LinhaQuebra[] {
  const grupos = new Map<string, FatoMatriz[]>();
  for (const f of todas) {
    const k = chave(f);
    grupos.set(k, [...(grupos.get(k) ?? []), f]);
  }
  return [...grupos.entries()]
    .map(([grupo, lista]) => {
      const r = resumoEstacao(lista, estacao, hoje, gestacaoLimite);
      return {
        grupo,
        expostas: r.expostas,
        prenhez: r.prenhez,
        natalidade: r.natalidade,
        desmama: r.desmama,
        kgPorExposta: r.kgPorExposta,
      };
    })
    .filter((l) => l.expostas > 0)
    .sort((a, b) => b.expostas - a.expostas || a.grupo.localeCompare(b.grupo));
}

interface LinhaConcepcao {
  grupo: string;
  inseminacoes: number;
  concepcao: Razao;
}

/** Concepção da IATF por touro/sêmen, partida ou inseminador. */
export function concepcaoPor(
  fatos: FatoMatriz[],
  hoje: string,
  campo: 'touro' | 'partida' | 'tecnico'
): LinhaConcepcao[] {
  const grupos = new Map<string, IaAvaliada[]>();
  for (const ia of inseminacoesAvaliadas(fatos, hoje)) {
    const k = ia[campo] ?? 'Não informado';
    grupos.set(k, [...(grupos.get(k) ?? []), ia]);
  }
  return [...grupos.entries()]
    .map(([grupo, l]) => ({
      grupo,
      inseminacoes: l.length,
      concepcao: pct(l.filter((i) => i.prenhe).length, l.length),
    }))
    .sort((a, b) => b.inseminacoes - a.inseminacoes || a.grupo.localeCompare(b.grupo));
}

interface RelacaoTouroVaca {
  lote: string;
  femeas: number;
  touros: number;
  femeasPorTouro: number;
  acima: boolean;
}

/** Fêmeas expostas do lote ÷ touros que passaram pelo lote na estação. Touro sem lote serve a todas. */
export function relacaoTouroVaca(
  fatos: FatoMatriz[],
  touros: TouroEstacao[],
  limite = RELACAO_TOURO_VACA_PADRAO
): RelacaoTouroVaca[] {
  const porLote = new Map<string | null, { nome: string; touros: Set<string> }>();
  for (const t of touros) {
    const g = porLote.get(t.lote_id) ?? {
      nome: t.lote_id ? (t.lote ?? 'Lote') : 'Todas as matrizes',
      touros: new Set<string>(),
    };
    g.touros.add(t.animal_id ?? t.identificacao.trim().toLowerCase());
    porLote.set(t.lote_id, g);
  }
  return [...porLote.entries()]
    .map(([loteId, g]) => {
      const femeas = fatos.filter((f) => loteId === null || f.lote_id === loteId).length;
      const femeasPorTouro = femeas / g.touros.size;
      return {
        lote: g.nome,
        femeas,
        touros: g.touros.size,
        femeasPorTouro,
        acima: femeasPorTouro > limite,
      };
    })
    .sort((a, b) => b.femeasPorTouro - a.femeasPorTouro);
}
