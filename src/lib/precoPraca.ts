/** Preço do boi gordo na praça do cliente (MER-02), como `fn_preco_boi_praca` devolve. */
import { dataBR, formatarCotacao } from './marketIndicators';

type OrigemPreco = 'COTACAO_CLIENTE' | 'OFERTAS' | 'INDICADOR_COM_BASE' | 'INDICADOR_SP_SEM_BASE';

export interface PrecoPraca {
  valor: number | null;
  data: string | null;
  origem: OrigemPreco | null;
  indicador_valor: number | null;
  indicador_data: string | null;
  base: number | null;
  praca_nome: string | null;
  praca_uf: string | null;
  fazenda_id: string | null;
  fazenda_nome: string | null;
  ofertas: number;
  taxa_mensal_pct: number;
}

export const AVISO_SEM_BASE =
  'Sem base da praça cadastrada: a margem considera o preço de São Paulo.';

/** "+R$ 5,00" / "−R$ 18,00" */
export const comSinal = (n: number): string =>
  `${n < 0 ? '−' : '+'}${formatarCotacao(Math.abs(n))}`;

/** De onde saiu o preço, em uma frase. */
export function descreverPrecoPraca(p: PrecoPraca | null | undefined): string {
  if (!p || p.valor === null) {
    return 'Sem preço: não há cotação, oferta vigente nem indicador disponível.';
  }
  const dia = dataBR(p.data);
  switch (p.origem) {
    case 'COTACAO_CLIENTE':
      return `Preço que você lançou em ${dia}`;
    case 'OFERTAS':
      return `Média de ${p.ofertas} ${p.ofertas === 1 ? 'oferta vigente' : 'ofertas vigentes'} da praça, a valor à vista (${String(p.taxa_mensal_pct).replace('.', ',')}% ao mês)`;
    case 'INDICADOR_COM_BASE':
      return `Indicador de São Paulo ${formatarCotacao(p.indicador_valor)} com base de ${comSinal(p.base ?? 0)} · ${dia}`;
    default:
      return `Indicador de São Paulo de ${dia}, sem ajuste para a sua praça`;
  }
}

/** A mesma origem em até 50 letras, para a linha de apoio do cartão (docs/padrao-indicadores.md). */
export function resumirPrecoPraca(p: PrecoPraca | null | undefined): string {
  if (!p || p.valor === null) {
    return 'Sem preço disponível';
  }
  const dia = dataBR(p.data);
  switch (p.origem) {
    case 'COTACAO_CLIENTE':
      return `Lançado por você em ${dia}`;
    case 'OFERTAS':
      return `Média de ${p.ofertas} ${p.ofertas === 1 ? 'oferta' : 'ofertas'}, à vista`;
    case 'INDICADOR_COM_BASE':
      return `Indicador de SP com a sua base · ${dia}`;
    default:
      return `Indicador de SP, sem ajuste · ${dia}`;
  }
}

/** Referência para comparar ofertas: o indicador ajustado pela base. Ofertas não entram, para não comparar com elas mesmas. */
export const referenciaDaPraca = (p: PrecoPraca | null | undefined): number | null =>
  p && p.indicador_valor !== null ? Number(p.indicador_valor) + Number(p.base ?? 0) : null;

/** Traz o preço de uma oferta com prazo para o valor à vista, à taxa mensal do cliente (MER-11). */
export function valorAVista(
  o: { preco: number; prazo_dias: number },
  taxaMensalPct: number
): number {
  const prazo = Number(o.prazo_dias) || 0;
  if (prazo <= 0 || !(taxaMensalPct > 0)) {
    return o.preco;
  }
  return o.preco / Math.pow(1 + taxaMensalPct / 100, prazo / 30);
}
