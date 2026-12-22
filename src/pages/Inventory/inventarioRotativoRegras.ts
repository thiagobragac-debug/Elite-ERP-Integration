export interface ContagemFeita {
  deposito_id?: string | null;
  status?: string | null;
  data?: string | null;
}

/** Vencido = passou o intervalo desde a última contagem concluída e não há outra em andamento. */
export function situacaoRotativa(
  depositoId: string,
  intervaloDias: number | null,
  contagens: ContagemFeita[],
  hoje: string
): { ultima: string | null; vencido: boolean } {
  const doDeposito = contagens.filter((c) => c.deposito_id === depositoId);
  const ultima =
    doDeposito
      .filter((c) => c.status === 'completed' && c.data)
      .map((c) => String(c.data).slice(0, 10))
      .sort()
      .pop() ?? null;
  const emAndamento = doDeposito.some((c) => c.status !== 'completed');
  if (!intervaloDias || emAndamento) {
    return { ultima, vencido: false };
  }
  if (!ultima) {
    return { ultima, vencido: true };
  }
  const dias = (Date.parse(hoje) - Date.parse(ultima)) / 86400000;
  return { ultima, vencido: dias >= intervaloDias };
}
