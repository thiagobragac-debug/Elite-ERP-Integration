/** EST-20: leitura fora da faixa permitida do depósito. Sem faixa cadastrada, não acusa. */
export function foraDaFaixa(
  temperatura: number,
  min: number | null | undefined,
  max: number | null | undefined
): boolean {
  return (
    (min !== null && min !== undefined && temperatura < Number(min)) ||
    (max !== null && max !== undefined && temperatura > Number(max))
  );
}
