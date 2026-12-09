/** Regras de tela do fechamento contábil (ADM-06) e do aviso de divergência com o rebanho (INT-12). */

export const MOTIVO_REABERTURA_MIN = 10;

export const motivoReaberturaValido = (motivo: string): boolean =>
  motivo.trim().length >= MOTIVO_REABERTURA_MIN;

export interface ResumoFechamento {
  pagar_abertos?: number;
  receber_abertos?: number;
  extrato_nao_conciliado?: number;
  notas_entrada_sem_titulo?: number;
}

const plural = (n: number, um: string, varios: string) => `${n} ${n === 1 ? um : varios}`;

/** Frases do resumo mostrado antes de fechar. Só o que tem pendência; vazio = tudo em dia. */
export function pendenciasDoFechamento(r: ResumoFechamento | null | undefined): string[] {
  const linhas: string[] = [];
  const pagar = Number(r?.pagar_abertos || 0);
  const receber = Number(r?.receber_abertos || 0);
  const extrato = Number(r?.extrato_nao_conciliado || 0);
  const notas = Number(r?.notas_entrada_sem_titulo || 0);
  if (pagar > 0) {
    linhas.push(`${plural(pagar, 'conta a pagar', 'contas a pagar')} do mês ainda em aberto`);
  }
  if (receber > 0) {
    linhas.push(`${plural(receber, 'conta a receber', 'contas a receber')} do mês ainda em aberto`);
  }
  if (extrato > 0) {
    linhas.push(
      `${plural(extrato, 'linha do extrato', 'linhas do extrato')} sem conciliar com o financeiro`
    );
  }
  if (notas > 0) {
    linhas.push(`${plural(notas, 'nota de entrada', 'notas de entrada')} sem título a pagar`);
  }
  return linhas;
}

/**
 * Aviso quando o fechamento do rebanho e o contábil do mesmo mês não andam juntos.
 * Só informa; não impede nada.
 */
export function avisoDivergenciaPeriodos(
  rebanhoFechado: boolean,
  contabilFechado: boolean
): string | null {
  if (rebanhoFechado && !contabilFechado) {
    return 'Rebanho fechado, mas o período contábil deste mês está aberto.';
  }
  if (!rebanhoFechado && contabilFechado) {
    return 'Período contábil fechado, mas o rebanho deste mês está aberto.';
  }
  return null;
}
