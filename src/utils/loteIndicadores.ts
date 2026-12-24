/**
 * Indicadores e alertas de um lote (bovinocultura) — regra ÚNICA, pura e testável.
 * O handler `lotes` monta os insumos (animais, pesos, GMD, carência) e a tela só exibe.
 */
import { concordar, quantos } from '../lib/concordar';
import { addDaysISO, daysBetween, projectDaysToTarget } from './zootecnia';

type NivelAlerta = 'danger' | 'warning' | 'info';

interface AlertaLote {
  nivel: NivelAlerta;
  texto: string;
}

export interface InsumosLote {
  status?: string | null;
  capacidade?: number | null;
  data_inicio?: string | null;
  data_fim_prevista?: string | null;
  gmd_alvo?: number | null;
  peso_alvo?: number | null;
  quantidade_animais: number;
  peso_medio: number | null;
  /** GMD de cada animal com GMD calculável (kg/dia). */
  gmds: number[];
  /** Animais do lote em carência sanitária de abate. */
  animais_em_carencia: number;
}

interface IndicadoresLote {
  gmd_real: number | null;
  dias_em_uso: number | null;
  dias_restantes: number | null;
  /** Data (YYYY-MM-DD) em que o peso médio alcança o peso-alvo mantido o GMD real. */
  projecao_peso_alvo: string | null;
  alertas: AlertaLote[];
}

/** GMD real abaixo de 85% da meta já é alerta (faixa usual de tolerância de campo). */
const TOLERANCIA_GMD = 0.85;
/** Dias de folga entre o fim previsto e a projeção antes de alertar. */
const FOLGA_PROJECAO_DIAS = 7;
/** Janela (dias) para avisar que o ciclo está terminando. */
const AVISO_FIM_CICLO_DIAS = 7;

const ORDEM: Record<NivelAlerta, number> = { danger: 0, warning: 1, info: 2 };

const fmtBR = (iso: string): string => iso.split('-').reverse().join('/');
const fmtGmd = (v: number): string => v.toFixed(3).replace('.', ',');

/** `hoje` em 'YYYY-MM-DD' (local) — injetável para teste. */
export function calcularIndicadoresLote(l: InsumosLote, hoje: string): IndicadoresLote {
  const status = (l.status || 'ATIVO').toUpperCase();
  const ativo = status === 'ATIVO';

  const gmd_real = l.gmds.length > 0 ? l.gmds.reduce((a, b) => a + b, 0) / l.gmds.length : null;

  const dias_em_uso = l.data_inicio ? daysBetween(l.data_inicio, hoje) : null;
  const dias_restantes = l.data_fim_prevista ? daysBetween(hoje, l.data_fim_prevista) : null;

  let projecao_peso_alvo: string | null = null;
  const alvo = Number(l.peso_alvo) || 0;
  if (alvo > 0 && l.peso_medio && l.peso_medio > 0) {
    const dias = projectDaysToTarget(l.peso_medio, alvo, gmd_real);
    if (dias !== null) {
      projecao_peso_alvo = addDaysISO(hoje, dias);
    }
  }

  const alertas: AlertaLote[] = [];
  if (ativo) {
    const cap = Number(l.capacidade) || 0;
    const ocupacao = cap > 0 ? (l.quantidade_animais / cap) * 100 : 0;
    if (cap > 0 && ocupacao > 100) {
      alertas.push({
        nivel: 'danger',
        texto: `Superlotado: ${l.quantidade_animais} de ${cap} cab.`,
      });
    } else if (cap > 0 && ocupacao > 90) {
      alertas.push({
        nivel: 'warning',
        texto: `Lotação em ${Math.round(ocupacao)}% da capacidade`,
      });
    }

    if (dias_restantes !== null && dias_restantes < 0) {
      alertas.push({
        nivel: 'danger',
        texto: concordar(`Ciclo previsto terminou há ${Math.abs(dias_restantes)} dia(s)`),
      });
    } else if (dias_restantes !== null && dias_restantes <= AVISO_FIM_CICLO_DIAS) {
      alertas.push({
        nivel: 'warning',
        texto: concordar(`Ciclo termina em ${dias_restantes} dia(s)`),
      });
    }

    const gmdAlvo = Number(l.gmd_alvo) || 0;
    if (gmd_real !== null && gmdAlvo > 0 && gmd_real < gmdAlvo * TOLERANCIA_GMD) {
      alertas.push({
        nivel: 'warning',
        texto: `GMD real ${fmtGmd(gmd_real)} abaixo da meta ${fmtGmd(gmdAlvo)} kg/dia`,
      });
    }

    if (projecao_peso_alvo && l.data_fim_prevista) {
      const atraso = daysBetween(l.data_fim_prevista, projecao_peso_alvo);
      if (atraso !== null && atraso > FOLGA_PROJECAO_DIAS) {
        alertas.push({
          nivel: 'warning',
          texto: `Peso-alvo projetado para ${fmtBR(projecao_peso_alvo)}, ${quantos(atraso, 'dia', 'dias')} após o fim previsto`,
        });
      }
    }

    if (l.animais_em_carencia > 0) {
      alertas.push({
        nivel: 'info',
        texto: concordar(
          `${l.animais_em_carencia} animal(is) em carência sanitária (bloqueia embarque)`
        ),
      });
    }

    if (l.quantidade_animais === 0) {
      alertas.push({ nivel: 'info', texto: 'Lote sem animais' });
    }

    const faltando: string[] = [];
    if (cap <= 0) {
      faltando.push('capacidade');
    }
    if (gmdAlvo <= 0) {
      faltando.push('meta de GMD');
    }
    if (alvo <= 0) {
      faltando.push('peso-alvo');
    }
    if (faltando.length > 0) {
      alertas.push({ nivel: 'info', texto: `Cadastro incompleto: defina ${faltando.join(', ')}` });
    }
  }

  alertas.sort((a, b) => ORDEM[a.nivel] - ORDEM[b.nivel]);
  return { gmd_real, dias_em_uso, dias_restantes, projecao_peso_alvo, alertas };
}
