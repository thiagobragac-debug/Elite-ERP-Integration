/** FRO-14: ponto de partida de um serviço do plano padrão. "Vencido" recua um intervalo inteiro. */
export function ultimoMedidorDoPlano(atual: number, intervalo?: number | null, vencido?: boolean) {
  return vencido && intervalo ? Math.max(atual - intervalo, 0) : atual;
}

export function ultimaDataDoPlano(hoje: string, dias?: number | null, vencido?: boolean) {
  if (!vencido || !dias) {
    return hoje;
  }
  const d = new Date(`${hoje}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - dias);
  return d.toISOString().slice(0, 10);
}
