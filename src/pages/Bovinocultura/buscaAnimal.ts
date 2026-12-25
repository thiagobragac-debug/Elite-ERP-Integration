/** BOV-A-11: chip ou brinco exato primeiro, depois quem começa com o texto, depois quem contém. */
export function pesoDaBusca(
  animal: { brinco?: string | null; brinco_eletronico?: string | null; nome?: string | null },
  texto: string
): number {
  const t = texto.trim().toLowerCase();
  const brinco = (animal.brinco ?? '').toLowerCase();
  const chip = (animal.brinco_eletronico ?? '').toLowerCase();
  if (brinco === t || (!!chip && chip === t)) {
    return 3;
  }
  if (brinco.startsWith(t)) {
    return 2;
  }
  if (brinco.includes(t)) {
    return 1;
  }
  // pelo nome (cavalo com marca, por exemplo): aparece na lista, mas quem escolhe é a pessoa
  return !!t && (animal.nome ?? '').toLowerCase().includes(t) ? 0.5 : 0;
}
