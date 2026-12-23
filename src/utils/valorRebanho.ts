/** G-06: valor do rebanho por categoria (cálculo puro). */
export interface AnimalValor {
  categoria: string | null;
  finalidade: string | null;
  peso_atual: number | null;
  peso_inicial: number | null;
}

/** Deságio da vaca gorda sobre a @ do boi, na falta de cotação própria da vaca. */
export const DESAGIO_VACA = 0.12;

const VACA_DE_CORTE = /corte|engorda|descarte/i;

export function valorDoRebanho(
  animais: AnimalValor[],
  precoArroba: number | null,
  precoBezerroCab: number | null,
  rendimentoPct: number
) {
  let arrobas = 0;
  let valor = 0;
  let semPeso = 0;
  let vacas = 0;
  let bezerros = 0;
  let matrizes = 0;
  let touros = 0;
  for (const a of animais) {
    const cat = (a.categoria || '').toLowerCase();
    // matrizes e touros são imobilizado: não entram no valor de venda
    if (cat.startsWith('touro')) {
      touros++;
      continue;
    }
    const vaca = cat.startsWith('vaca') || cat.startsWith('matriz');
    if (vaca && !VACA_DE_CORTE.test(a.finalidade || '')) {
      matrizes++;
      continue;
    }
    if (cat.startsWith('bezerr') && precoBezerroCab) {
      bezerros++;
      valor += precoBezerroCab;
      continue;
    }
    const kg = Number(a.peso_atual) || Number(a.peso_inicial) || 0;
    if (kg <= 0) {
      semPeso++;
      continue;
    }
    const arr = (kg * (rendimentoPct / 100)) / 15;
    arrobas += arr;
    if (vaca) {
      vacas++;
    }
    if (precoArroba) {
      valor += arr * precoArroba * (vaca ? 1 - DESAGIO_VACA : 1);
    }
  }
  return {
    arrobas,
    valor: precoArroba ? valor : null,
    semPeso,
    vacas,
    bezerros,
    matrizes,
    touros,
  };
}
