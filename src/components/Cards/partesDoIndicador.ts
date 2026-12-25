/** Separa o valor e a frase de apoio do cartão nas partes do desenho (docs/padrao-indicadores.md). */
export interface PartesDoIndicador {
  numero: string;
  /** Palavra pequena colada ao número: "kg", "kg/dia", "ativos". */
  unidade: string;
  /** Dois ou mais fatos com valor e descrição: viram colunas à frente do número. */
  fatos: { valor: string; descricao: string }[];
  /** Frase inteira, quando não é o caso de colunas. */
  frase: string;
}

const SO_NUMERO = /^[+\-−]?\d[\d.,]*$/;
const NUMERO_E_UNIDADE = /^([+\-−]?\d[\d.,]*)\s+(\D+)$/;
const FATO = /^((?:R\$\s?)?[+\-−]?\d[\d.,]*(?:\s?(?:@|%|kg|UA|ha))?)\s+(\D.*)$/;
const MAIOR_UNIDADE = 12;
export const SEM_VALOR = '---';
const SO_UNIDADE = /^(@|%|kg|UA|ha|L|t)$/;

export function partesDoIndicador(valor: string, apoio = ''): PartesDoIndicador {
  let texto = valor.trim();
  // "Sem dados", "Sem custo": não é número. O lugar do número mostra o traço e a frase explica.
  if (/^sem /i.test(texto)) {
    apoio = apoio.trim() || texto;
    texto = SEM_VALOR;
  }
  if (texto === SEM_VALOR && !apoio.trim()) {
    apoio = 'Sem dados';
  }
  const comUnidade = NUMERO_E_UNIDADE.exec(texto);
  const numero = comUnidade ? comUnidade[1] : texto;
  let unidade = comUnidade ? comUnidade[2].trim() : '';
  let frase = apoio.trim();

  // "507" com "507 ativos": o número não se repete, a palavra vira a unidade.
  if (!unidade && SO_NUMERO.test(numero) && frase.startsWith(`${numero} `)) {
    const resto = frase.slice(numero.length).trim();
    if (!/\d/.test(resto)) {
      // palavra curta vira a unidade; frase maior fica à frente, só sem o número repetido
      const curta = resto.length <= MAIOR_UNIDADE && !/^d[aeo]s? /.test(resto);
      unidade = curta ? resto : '';
      frase = curta ? '' : resto;
    }
  }

  const pedacos = frase ? frase.split(' · ').map((p) => FATO.exec(p.trim())) : [];
  if (pedacos.length < 2 || pedacos.some((p) => !p || SO_UNIDADE.test(p[2]))) {
    return { numero, unidade, fatos: [], frase };
  }
  return {
    numero,
    unidade,
    fatos: pedacos.map((p) => ({ valor: p![1], descricao: p![2] })),
    frase: '',
  };
}

/** Menor largura, em letras, com que o texto cabe em até `linhas` linhas sem partir palavra. */
export function larguraEmLetras(texto: string, linhas: number): number {
  // só o espaço comum quebra linha: "R$ 1.900,00" anda junto
  const palavras = texto.trim().split(/ +/);
  const cabe = (largura: number) => {
    let usadas = 1;
    let atual = 0;
    for (const { length } of palavras) {
      const junto = atual === 0 ? length : atual + 1 + length;
      if (junto > largura) {
        usadas += 1;
        atual = length;
      } else {
        atual = junto;
      }
    }
    return usadas <= linhas;
  };
  let largura = Math.max(...palavras.map((p) => p.length));
  while (!cabe(largura)) {
    largura += 1;
  }
  return largura;
}

const LETRA_DO_APOIO = 6.6; // px por letra, no tamanho de 12px
const LETRA_DO_FATO = 7.6; // px por letra do valor, em 13px e negrito
const LETRA_DO_SELO = 7;
const MARGEM_DO_SELO = 18;
const ENTRE_FATOS = 19;
export const SELO_MAX = 18; // letras: aviso maior que isto fica como texto colorido e quebra linha

/** Quantos px o apoio precisa para ficar à frente do número: o número cede letra até caber. */
export function larguraDoApoio({ fatos, frase }: PartesDoIndicador, selo: boolean): number {
  if (fatos.length > 0) {
    const colunas = fatos.map((f) =>
      Math.max(f.valor.length * LETRA_DO_FATO, f.descricao.length * LETRA_DO_APOIO * 0.92)
    );
    return Math.ceil(colunas.reduce((a, b) => a + b, 0) + ENTRE_FATOS * (fatos.length - 1));
  }
  if (!frase) {
    return 0;
  }
  if (selo) {
    return Math.ceil(frase.length * LETRA_DO_SELO + MARGEM_DO_SELO);
  }
  return Math.ceil(larguraEmLetras(frase, frase.length > 22 ? 3 : 2) * LETRA_DO_APOIO);
}

/** Verde e vermelho só com valor na tela; explicação longa e variação zero não são resultado bom. */
export function tomDoApoio(
  tom: 'up' | 'down' | 'neutral',
  { numero, frase, fatos }: PartesDoIndicador
): 'up' | 'down' | 'neutral' {
  if (numero === SEM_VALOR || /^[+-]?0(,0+)?%/.test(frase)) {
    return 'neutral';
  }
  return tom === 'up' && (fatos.length > 0 || frase.length > SELO_MAX) ? 'neutral' : tom;
}

const MES = /^[a-zç]{3}\.?\/\d{2}$/i;

/** Legenda do meio das barras: barras por mês dizem sempre "Mês a mês". */
export const legendaDasBarras = (primeira: string, ultima: string, legenda: string): string =>
  MES.test(primeira) && MES.test(ultima) && primeira !== ultima ? 'Mês a mês' : legenda;
