/** BOV-A-11: separa os animais escolhidos por lote de origem (quem já está no destino fica de fora). */
export function gruposDeApartacao(
  animais: { id: string; lote_id?: string | null }[],
  destino: string
): { origem: string | null; ids: string[] }[] {
  const grupos = new Map<string | null, string[]>();
  animais
    .filter((a) => (a.lote_id ?? null) !== destino)
    .forEach((a) => {
      const origem = a.lote_id ?? null;
      grupos.set(origem, [...(grupos.get(origem) ?? []), a.id]);
    });
  return [...grupos].map(([origem, ids]) => ({ origem, ids }));
}
