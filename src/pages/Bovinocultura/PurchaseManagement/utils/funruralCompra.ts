import type { ConfigFiscal } from '../../../../hooks/useConfigFiscal';

export interface RetencaoFunrural {
  valor: number;
  inss: number;
  senar: number;
}

const round2 = (n: number) => Math.round((n + Number.EPSILON) * 100) / 100;
const num = (v: unknown) => {
  const n = parseFloat(String(v ?? '').replace(',', '.'));
  return Number.isFinite(n) ? n : 0;
};

/**
 * COM-18 item 5: prévia da retenção de Funrural/SENAR na compra de gado de produtor rural PF. É só o que a tela
 * mostra; o servidor recalcula com as mesmas regras (config ligada, empresa PJ, vendedor produtor PF que não
 * foi marcado "não retém", base = valor da compra - desconto) e não confia neste número.
 */
export function calcularRetencaoFunrural(p: {
  config: Pick<
    ConfigFiscal,
    | 'tipo_pessoa'
    | 'funrural_animais_retem'
    | 'funrural_animais_aliq_inss'
    | 'funrural_animais_aliq_senar'
  > | null;
  fornecedor: {
    produtor_rural?: boolean;
    tipo_pessoa?: string;
    funrural_retem?: boolean | null;
  } | null;
  valorTotal: unknown;
  valorDesconto: unknown;
  gerarFinanceiro: boolean;
}): RetencaoFunrural {
  const zero = { valor: 0, inss: 0, senar: 0 };
  const { config, fornecedor } = p;
  if (
    !p.gerarFinanceiro ||
    !config?.funrural_animais_retem ||
    config.tipo_pessoa !== 'PJ' ||
    !fornecedor?.produtor_rural ||
    fornecedor.tipo_pessoa !== 'PF' ||
    fornecedor.funrural_retem === false
  ) {
    return zero;
  }
  const base = Math.max(0, num(p.valorTotal) - num(p.valorDesconto));
  const inss = round2((base * (config.funrural_animais_aliq_inss ?? 1.3)) / 100);
  const senar = round2((base * (config.funrural_animais_aliq_senar ?? 0.2)) / 100);
  return { valor: round2(inss + senar), inss, senar };
}
