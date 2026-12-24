import { concordar } from '../../../lib/concordar';
/**
 * Textos do custo por hora/km da máquina (PCT-11 · FRO-01). Os números vêm da visão
 * `vw_frota_custo_maquina`, que calcula o custo do MESMO período do uso medido (da primeira à
 * última leitura de medidor), e só devolve custo com 3+ leituras, 30+ dias e uso mínimo.
 */

type MotivoSemCusto = 'POUCAS_LEITURAS' | 'TRECHO_CURTO' | 'USO_BAIXO';

interface CustoMaquinaLinha {
  custo_por_unidade?: number | string | null;
  combustivel?: number | string | null;
  manutencao?: number | string | null;
  depreciacao?: number | string | null;
  /** Despesas de nota apropriadas à máquina. */
  aluguel_juros?: number | string | null;
  consumo_intervalo?: number | string | null;
  despesas_notas?: number | string | null;
  depreciacao_por_unidade?: number | string | null;
  depreciada?: boolean | null;
  uso?: number | string | null;
  leituras?: number | string | null;
  dias_trecho?: number | string | null;
  data_ini_trecho?: string | null;
  data_fim_trecho?: string | null;
  motivo_sem_custo?: MotivoSemCusto | string | null;
}

const brl = (n: unknown) =>
  Number(n || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const numBR = (n: unknown) => Number(n || 0).toLocaleString('pt-BR');

/** "2026-12-09" → "09/12" (sem passar por Date, para não deslocar o dia pelo fuso). */
export function diaMes(iso?: string | null): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(iso || '');
  return m ? `${m[3]}/${m[2]}` : '';
}

function temCusto(c?: CustoMaquinaLinha | null): c is CustoMaquinaLinha {
  return !!c && c.custo_por_unidade !== null && c.custo_por_unidade !== undefined;
}

/** Valor mostrado na coluna "Custo por hora/km". */
export function textoCustoMaquina(c: CustoMaquinaLinha | undefined, unidade: 'h' | 'km'): string {
  if (!temCusto(c)) {
    return 'Sem dados de uso suficientes';
  }
  return `${brl(c.custo_por_unidade)}/${unidade}`;
}

/** Explicação do motivo de não haver custo. */
export function textoMotivoSemCusto(c: CustoMaquinaLinha, unidade: 'h' | 'km'): string {
  switch (c.motivo_sem_custo) {
    case 'TRECHO_CURTO':
      return concordar(
        `As leituras de medidor cobrem só ${numBR(c.dias_trecho)} dia(s); para calcular o custo por ${unidade} precisa de 30 dias ou mais.`
      );
    case 'USO_BAIXO':
      return `O uso medido (${numBR(c.uso)} ${unidade}) é pequeno demais para um custo confiável; precisa de pelo menos ${unidade === 'km' ? '1.000 km' : '50 h'}.`;
    case 'POUCAS_LEITURAS':
    default:
      return `Para calcular o custo por ${unidade}, registre ao menos 3 abastecimentos com a leitura do medidor (hoje ${numBR(c.leituras)}).`;
  }
}

/** Dica (tooltip) da coluna: o cálculo do período ou o motivo de não haver custo. */
export function dicaCustoMaquina(c: CustoMaquinaLinha | undefined, unidade: 'h' | 'km'): string {
  if (!c) {
    return '';
  }
  if (!temCusto(c)) {
    return textoMotivoSemCusto(c, unidade);
  }
  return `Entre ${diaMes(c.data_ini_trecho)} e ${diaMes(c.data_fim_trecho)}: combustível ${brl(c.combustivel)} + oficina ${brl(c.manutencao)} ${Number(c.despesas_notas) > 0 ? `+ notas ${brl(c.despesas_notas)} ` : ''}${Number(c.aluguel_juros) > 0 ? `+ aluguel/juros ${brl(c.aluguel_juros)} ` : ''}+ depreciação ${brl(c.depreciacao)} (${brl(c.depreciacao_por_unidade)} por ${unidade}${c.depreciada ? ' — já passou da vida útil, não deprecia mais' : ''}) sobre ${numBR(c.uso)} ${unidade} de uso (leituras do medidor).${c.consumo_intervalo ? ` Consumo médio: ${numBR(c.consumo_intervalo)} L/${unidade}.` : ''} Sem operador nem seguro.`;
}
