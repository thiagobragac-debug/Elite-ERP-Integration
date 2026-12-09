import { parseLocalDate } from './zootecnia';

/**
 * Regras do CICLO reprodutivo da matriz, calculadas a partir do histórico de
 * eventos (e não do último lançamento isolado).
 *
 * - Um toque "Prenha" fica ATIVO até o próximo desfecho conclusivo do mesmo
 *   animal: parto, aborto, novo toque Vazia ou novo toque Prenha (reconfirmação).
 * - A data de concepção é, em ordem: data_cobertura gravada → data do toque
 *   menos os dias de gestação informados → (último recurso) a própria data do
 *   toque, o que SUBESTIMA a gestação e deve ser sinalizado na tela.
 */

export interface EventoReproBase {
  id: string;
  animal_id?: string | null;
  tipo_evento?: string | null;
  resultado?: string | null;
  data_evento?: string | null;
  dias_gestacao?: number | string | null;
  data_cobertura?: string | null;
  created_at?: string | null;
  animais?: { brinco?: string | null; raca?: string | null } | null;
}

export type SituacaoGestacao = 'ATIVA' | 'PARTO' | 'ABORTO' | 'REVERTIDA' | 'RECONFIRMADA';

export interface InfoGestacao {
  situacao: SituacaoGestacao;
  /** Data do desfecho (parto/aborto/toque vazio) quando a gestação já foi encerrada. */
  dataDesfecho: string | null;
  previsaoParto: Date | null;
  diasGestacao: number;
  progressoGestacao: number;
  /** Prevista para antes de hoje e sem parto lançado. */
  atrasada: boolean;
  /** Concepção estimada pela data do diagnóstico (previsão tende a ficar atrasada). */
  concepcaoEstimada: boolean;
}

type Conclusivo = 'PRENHA' | 'VAZIA' | 'PARTO' | 'ABORTO';

export function classificarEvento(e: EventoReproBase): Conclusivo | null {
  if (e.tipo_evento === 'Palpação') {
    if (e.resultado === 'Prenha') {
      return 'PRENHA';
    }
    if (e.resultado === 'Vazia') {
      return 'VAZIA';
    }
    return null; // Duvidosa/Pendente não decide nada
  }
  if (e.tipo_evento === 'Parto') {
    return e.resultado === 'Aborto' ? 'ABORTO' : 'PARTO';
  }
  return null;
}

function addDias(d: Date, dias: number): Date {
  const r = new Date(d.getTime());
  r.setDate(r.getDate() + dias);
  return r;
}

function diffDias(a: Date, b: Date): number {
  return Math.round((b.getTime() - a.getTime()) / 86400000);
}

function ordenar(a: EventoReproBase, b: EventoReproBase): number {
  const da = a.data_evento || '';
  const db = b.data_evento || '';
  if (da !== db) {
    return da < db ? -1 : 1;
  }
  const ca = a.created_at || '';
  const cb = b.created_at || '';
  return ca < cb ? -1 : ca > cb ? 1 : 0;
}

export type TipoAlertaRepro =
  | 'PARTO_ATRASADO'
  | 'PARTO_PROXIMO'
  | 'DIAGNOSTICO_PENDENTE'
  | 'SEM_RECOBERTURA';

export interface AlertaRepro {
  tipo: TipoAlertaRepro;
  animal_id: string;
  brinco: string;
  /** Dias de atraso/espera (depende do tipo) e a data de referência (AAAA-MM-DD). */
  dias: number;
  data: string | null;
}

export interface AnaliseCiclo {
  /** Pendências de manejo que pedem ação (ver TipoAlertaRepro). */
  alertas: AlertaRepro[];
  porEvento: Map<string, InfoGestacao>;
  /** Toques "Prenha" ainda ativos (um por animal). */
  ativas: Array<EventoReproBase & InfoGestacao>;
  /** Animais cujo último desfecho conclusivo é um toque Vazia. */
  vazias: number;
  /** Intervalo médio entre partos (dias) e quantos intervalos entraram na média. */
  intervaloEntrePartos: { dias: number; amostra: number } | null;
}

export function analisarCiclo(
  eventos: EventoReproBase[],
  gestacaoDias: (raca?: string | null) => number,
  hojeStr: string
): AnaliseCiclo {
  const hoje = parseLocalDate(hojeStr) ?? new Date();
  const porAnimal = new Map<string, EventoReproBase[]>();
  for (const e of eventos) {
    if (!e.animal_id) {
      continue;
    }
    const lista = porAnimal.get(e.animal_id) ?? [];
    lista.push(e);
    porAnimal.set(e.animal_id, lista);
  }

  const porEvento = new Map<string, InfoGestacao>();
  const ativas: Array<EventoReproBase & InfoGestacao> = [];
  let vazias = 0;
  const intervalos: number[] = [];
  const alertas: AlertaRepro[] = [];

  for (const lista of porAnimal.values()) {
    const ordenados = [...lista].sort(ordenar);
    const conclusivos = ordenados
      .map((e) => ({ e, tipo: classificarEvento(e) }))
      .filter((x): x is { e: EventoReproBase; tipo: Conclusivo } => x.tipo !== null);

    conclusivos.forEach((atual, i) => {
      if (atual.tipo !== 'PRENHA') {
        return;
      }
      const prox = conclusivos[i + 1];
      const gest = gestacaoDias(atual.e.animais?.raca);

      const dias = Number(atual.e.dias_gestacao) || 0;
      const dataDiag = parseLocalDate(atual.e.data_evento);
      const dataCob = parseLocalDate(atual.e.data_cobertura);
      let concepcao: Date | null = dataCob;
      let concepcaoEstimada = false;
      if (!concepcao && dataDiag) {
        if (dias > 0) {
          concepcao = addDias(dataDiag, -dias);
        } else {
          // Sem dias informados: usa a última cobertura (IATF/Monta) anterior ao toque,
          // numa janela de 330 dias; só em último caso assume a data do próprio toque.
          const cob = [...ordenados].reverse().find((x) => {
            if (x.tipo_evento !== 'IATF' && x.tipo_evento !== 'Monta') {
              return false;
            }
            const d = parseLocalDate(x.data_evento);
            return !!d && d.getTime() <= dataDiag.getTime() && diffDias(d, dataDiag) <= 330;
          });
          const dCob = cob ? parseLocalDate(cob.data_evento) : null;
          if (dCob) {
            concepcao = dCob;
          } else {
            concepcao = dataDiag;
            concepcaoEstimada = true;
          }
        }
      }

      const previsao = concepcao ? addDias(concepcao, gest) : null;
      const diasGest = concepcao ? Math.max(0, diffDias(concepcao, hoje)) : 0;

      let situacao: SituacaoGestacao = 'ATIVA';
      let dataDesfecho: string | null = null;
      if (prox) {
        dataDesfecho = prox.e.data_evento ?? null;
        situacao =
          prox.tipo === 'PARTO'
            ? 'PARTO'
            : prox.tipo === 'ABORTO'
              ? 'ABORTO'
              : prox.tipo === 'VAZIA'
                ? 'REVERTIDA'
                : 'RECONFIRMADA';
      }

      const info: InfoGestacao = {
        situacao,
        dataDesfecho,
        previsaoParto: previsao,
        diasGestacao: diasGest,
        progressoGestacao: Math.min(100, (diasGest / gest) * 100),
        atrasada: situacao === 'ATIVA' && !!previsao && previsao.getTime() < hoje.getTime(),
        concepcaoEstimada,
      };
      porEvento.set(atual.e.id, info);
      if (situacao === 'ATIVA') {
        ativas.push({ ...atual.e, ...info });
      }
    });

    const ultimo = conclusivos[conclusivos.length - 1];
    if (ultimo?.tipo === 'VAZIA') {
      vazias += 1;
    }

    // ── Alertas de manejo (por matriz) ──────────────────────────────────────
    const brinco = lista[0]?.animais?.brinco || '—';
    const animalId = lista[0]?.animal_id || '';
    const ativa = ativas.find((a) => a.animal_id === animalId);
    if (ativa?.previsaoParto) {
      const falta = diffDias(hoje, ativa.previsaoParto);
      if (falta < 0) {
        alertas.push({
          tipo: 'PARTO_ATRASADO',
          animal_id: animalId,
          brinco,
          dias: -falta,
          data: ativa.data_evento ?? null,
        });
      } else if (falta <= 15) {
        alertas.push({
          tipo: 'PARTO_PROXIMO',
          animal_id: animalId,
          brinco,
          dias: falta,
          data: ativa.data_evento ?? null,
        });
      }
    }
    const ultimoConclusivo = conclusivos[conclusivos.length - 1];
    const ultimaCob = [...ordenados]
      .reverse()
      .find((x) => x.tipo_evento === 'IATF' || x.tipo_evento === 'Monta');
    const dUltimaCob = ultimaCob ? parseLocalDate(ultimaCob.data_evento) : null;
    // Cobertura sem diagnóstico depois: ultrassom é confiável a partir de ~30 dias.
    if (
      dUltimaCob &&
      (!ultimoConclusivo || (ultimoConclusivo.e.data_evento ?? '') < (ultimaCob?.data_evento ?? ''))
    ) {
      const desde = diffDias(dUltimaCob, hoje);
      if (desde >= 30 && desde <= 120) {
        alertas.push({
          tipo: 'DIAGNOSTICO_PENDENTE',
          animal_id: animalId,
          brinco,
          dias: desde,
          data: ultimaCob?.data_evento ?? null,
        });
      }
    }
    // Vazia/aborto/parto sem nova cobertura: vazia >21 d, pós-parto >60 d.
    if (ultimoConclusivo && ultimoConclusivo.tipo !== 'PRENHA') {
      const dRef = parseLocalDate(ultimoConclusivo.e.data_evento);
      const cobDepois = !!dUltimaCob && !!dRef && dUltimaCob.getTime() >= dRef.getTime();
      if (dRef && !cobDepois) {
        const desde = diffDias(dRef, hoje);
        const limite = ultimoConclusivo.tipo === 'VAZIA' ? 21 : 60;
        if (desde > limite) {
          alertas.push({
            tipo: 'SEM_RECOBERTURA',
            animal_id: animalId,
            brinco,
            dias: desde,
            data: ultimoConclusivo.e.data_evento ?? null,
          });
        }
      }
    }

    // Intervalo entre partos: só partos de cria nascida (aborto não conta).
    const partos = conclusivos.filter((c) => c.tipo === 'PARTO').map((c) => c.e.data_evento);
    for (let i = 1; i < partos.length; i++) {
      const a = parseLocalDate(partos[i - 1]);
      const b = parseLocalDate(partos[i]);
      if (a && b) {
        const d = diffDias(a, b);
        if (d > 0) {
          intervalos.push(d);
        }
      }
    }
  }

  const intervaloEntrePartos = intervalos.length
    ? {
        dias: Math.round(intervalos.reduce((s, v) => s + v, 0) / intervalos.length),
        amostra: intervalos.length,
      }
    : null;

  return { porEvento, ativas, vazias, intervaloEntrePartos, alertas };
}

// ── Taxa de prenhez sobre as matrizes EXPOSTAS ───────────────────────────────

export interface EventoCobertura {
  animal_id?: string | null;
  tipo_evento?: string | null;
  resultado?: string | null;
  data_evento?: string | null;
  status?: string | null;
  dias_gestacao?: number | null;
  data_cobertura?: string | null;
}

export interface TaxaPrenhezExpostas {
  expostas: number;
  prenhas: number;
  /** Percentual (0–100) ou null quando não há matriz exposta. */
  taxaPct: number | null;
}

/** Dias mínimos entre a cobertura e o toque para a matriz já poder ser avaliada. */
export const DIAS_MINIMOS_PARA_DIAGNOSTICO = 30;
/** Janela de exposição considerada (dias para trás a partir de hoje). */
export const JANELA_EXPOSICAO_DIAS = 365;

/**
 * Taxa de prenhez = matrizes prenhas ÷ matrizes expostas (cobertas por IATF ou monta, na janela).
 * Antes o denominador eram só as matrizes já diagnosticadas: vaca coberta e ainda sem toque (ou
 * com toque vazio esquecido) saía da conta e a taxa aparecia inflada.
 *
 * Exposta: tem IATF/Monta concluída entre (hoje − 365 d) e (hoje − 30 d) — antes disso ainda é
 * cedo para tocar. Prenha: tem toque "Prenha" em data igual ou posterior à última cobertura da
 * janela. Cada matriz conta uma vez.
 */
export function taxaPrenhezSobreExpostas(
  eventos: EventoCobertura[],
  hoje: Date,
  janelaDias = JANELA_EXPOSICAO_DIAS,
  diasMinimos = DIAS_MINIMOS_PARA_DIAGNOSTICO
): TaxaPrenhezExpostas {
  const limiteRecente = new Date(hoje.getTime());
  limiteRecente.setDate(limiteRecente.getDate() - diasMinimos);
  const limiteAntigo = new Date(hoje.getTime());
  limiteAntigo.setDate(limiteAntigo.getDate() - janelaDias);

  const ultimaCobertura = new Map<string, Date>();
  for (const e of eventos) {
    if (!e.animal_id || (e.tipo_evento !== 'IATF' && e.tipo_evento !== 'Monta')) {
      continue;
    }
    if (e.status && e.status !== 'completed') {
      continue;
    }
    const d = parseLocalDate(e.data_evento);
    if (!d || d > limiteRecente || d < limiteAntigo) {
      continue;
    }
    const atual = ultimaCobertura.get(e.animal_id);
    if (!atual || d > atual) {
      ultimaCobertura.set(e.animal_id, d);
    }
  }

  let prenhas = 0;
  for (const [animalId, cobertura] of ultimaCobertura) {
    const positivo = eventos.some((e) => {
      if (e.animal_id !== animalId || e.tipo_evento !== 'Palpação' || e.resultado !== 'Prenha') {
        return false;
      }
      const d = parseLocalDate(e.data_evento);
      return !!d && d >= cobertura;
    });
    if (positivo) {
      prenhas += 1;
    }
  }
  const expostas = ultimaCobertura.size;
  return { expostas, prenhas, taxaPct: expostas > 0 ? (prenhas / expostas) * 100 : null };
}

// ── Estação de monta ─────────────────────────────────────────────────────────

export interface JanelaEstacao {
  data_inicio: string;
  data_fim: string;
}

export type SituacaoEstacao = 'FUTURA' | 'EM_ANDAMENTO' | 'ENCERRADA';

export interface IndicadoresEstacao {
  situacao: SituacaoEstacao;
  /** Matrizes cobertas (IATF ou monta concluída) dentro da janela; cada matriz conta uma vez. */
  expostas: number;
  prenhas: number;
  vazias: number;
  /** Cobertas há menos de {diasMinimos} dias: ainda é cedo para o toque (fora da taxa). */
  aguardandoDiagnostico: number;
  /** Cobertas há tempo suficiente, mas sem toque conclusivo lançado (precisa de atenção). */
  semDiagnostico: number;
  /** Prenhas ÷ (expostas − aguardando). Null quando nenhuma matriz já pode ser avaliada. */
  taxaPrenhezPct: number | null;
  iatf: { expostas: number; prenhas: number };
  monta: { expostas: number; prenhas: number };
}

/** Dias depois do fim da estação em que um toque ainda é diagnóstico dela (consultas devem trazer até aqui). */
export const DIAS_TOQUE_APOS_FIM_ESTACAO = 150;

/**
 * Indicadores de UMA estação de monta, a partir dos eventos reprodutivos que caem na sua janela.
 * - Exposta: tem IATF/Monta (status concluído ou vazio) com data entre início e fim da estação.
 *   Se houver mais de uma cobertura na janela, vale a última (é a que define a prenhez).
 * - Prenha/vazia: último toque conclusivo (Prenha/Vazia) DEPOIS da cobertura (no mesmo dia não
 *   conta) e até o teto da estação: o menor entre fim + 150 dias e o dia anterior à próxima
 *   cobertura da matriz depois do fim da estação. Assim, o toque de uma estação seguinte nunca
 *   muda a taxa de uma estação encerrada.
 * - Aguardando: sem toque conclusivo e coberta há menos de `diasMinimos` dias.
 */
export function indicadoresEstacao(
  eventos: EventoCobertura[],
  janela: JanelaEstacao,
  hoje: Date,
  diasMinimos = DIAS_MINIMOS_PARA_DIAGNOSTICO
): IndicadoresEstacao {
  const ini = parseLocalDate(janela.data_inicio);
  const fim = parseLocalDate(janela.data_fim);
  const base: IndicadoresEstacao = {
    situacao: 'ENCERRADA',
    expostas: 0,
    prenhas: 0,
    vazias: 0,
    aguardandoDiagnostico: 0,
    semDiagnostico: 0,
    taxaPrenhezPct: null,
    iatf: { expostas: 0, prenhas: 0 },
    monta: { expostas: 0, prenhas: 0 },
  };
  if (!ini || !fim) {
    return base;
  }
  base.situacao = hoje < ini ? 'FUTURA' : hoje <= fim ? 'EM_ANDAMENTO' : 'ENCERRADA';

  const tetoFixo = new Date(fim.getTime());
  tetoFixo.setDate(tetoFixo.getDate() + DIAS_TOQUE_APOS_FIM_ESTACAO);

  // Uma passada só: separa por matriz a última cobertura da janela, a próxima cobertura depois
  // do fim e os toques conclusivos (a estação de uma fazenda grande passa de mil eventos).
  const ultima = new Map<string, { data: Date; metodo: 'IATF' | 'Monta' }>();
  const proxima = new Map<string, Date>();
  const toques = new Map<string, { data: Date; resultado: 'Prenha' | 'Vazia' }[]>();
  for (const e of eventos) {
    if (!e.animal_id) {
      continue;
    }
    const d = parseLocalDate(e.data_evento);
    if (!d) {
      continue;
    }
    if (e.tipo_evento === 'IATF' || e.tipo_evento === 'Monta') {
      if (e.status && e.status !== 'completed') {
        continue;
      }
      if (d >= ini && d <= fim) {
        const atual = ultima.get(e.animal_id);
        if (!atual || d > atual.data) {
          ultima.set(e.animal_id, { data: d, metodo: e.tipo_evento });
        }
      } else if (d > fim) {
        const prox = proxima.get(e.animal_id);
        if (!prox || d < prox) {
          proxima.set(e.animal_id, d);
        }
      }
    } else if (
      e.tipo_evento === 'Palpação' &&
      (e.resultado === 'Prenha' || e.resultado === 'Vazia')
    ) {
      const lista = toques.get(e.animal_id) ?? [];
      lista.push({ data: d, resultado: e.resultado });
      toques.set(e.animal_id, lista);
    }
  }

  const limiteRecente = new Date(hoje.getTime());
  limiteRecente.setDate(limiteRecente.getDate() - diasMinimos);

  for (const [animalId, cob] of ultima) {
    let teto = tetoFixo;
    const prox = proxima.get(animalId);
    if (prox) {
      const antesDaProxima = new Date(prox.getTime());
      antesDaProxima.setDate(antesDaProxima.getDate() - 1);
      if (antesDaProxima < teto) {
        teto = antesDaProxima;
      }
    }
    let toque: { data: Date; resultado: 'Prenha' | 'Vazia' } | null = null;
    for (const t of toques.get(animalId) ?? []) {
      if (t.data > cob.data && t.data <= teto && (!toque || t.data >= toque.data)) {
        toque = t;
      }
    }
    const grupo = cob.metodo === 'IATF' ? base.iatf : base.monta;
    base.expostas += 1;
    grupo.expostas += 1;
    if (toque?.resultado === 'Prenha') {
      base.prenhas += 1;
      grupo.prenhas += 1;
    } else if (toque?.resultado === 'Vazia') {
      base.vazias += 1;
    } else if (cob.data > limiteRecente) {
      base.aguardandoDiagnostico += 1;
    } else {
      base.semDiagnostico += 1;
    }
  }

  const avaliaveis = base.expostas - base.aguardandoDiagnostico;
  base.taxaPrenhezPct = avaliaveis > 0 ? (base.prenhas / avaliaveis) * 100 : null;
  return base;
}
