import { describe, expect, it } from 'vitest';
import { calcularRetencaoFunrural } from './funruralCompra';

const cfg = {
  tipo_pessoa: 'PJ' as const,
  funrural_animais_retem: true,
  funrural_animais_aliq_inss: 1.3,
  funrural_animais_aliq_senar: 0.2,
};
const pf = { produtor_rural: true, tipo_pessoa: 'PF', funrural_retem: null };
const base = { valorTotal: '10000', valorDesconto: '', gerarFinanceiro: true };

describe('calcularRetencaoFunrural (COM-18 item 5)', () => {
  it('retém 1,3% + 0,2% do valor sem desconto quando tudo cabe', () => {
    expect(calcularRetencaoFunrural({ ...base, config: cfg, fornecedor: pf })).toEqual({
      valor: 150,
      inss: 130,
      senar: 20,
    });
    expect(
      calcularRetencaoFunrural({ ...base, valorDesconto: '1000', config: cfg, fornecedor: pf })
        .valor
    ).toBe(135);
  });

  it('usa as alíquotas configuradas', () => {
    const r = calcularRetencaoFunrural({
      ...base,
      config: { ...cfg, funrural_animais_aliq_inss: 2, funrural_animais_aliq_senar: 0.5 },
      fornecedor: pf,
    });
    expect(r.valor).toBe(250);
  });

  it.each([
    ['desligada', { ...cfg, funrural_animais_retem: false }, pf, true],
    ['empresa PF', { ...cfg, tipo_pessoa: 'PF' as const }, pf, true],
    ['vendedor PJ', cfg, { ...pf, tipo_pessoa: 'PJ' }, true],
    ['não é produtor rural', cfg, { ...pf, produtor_rural: false }, true],
    ['fornecedor não retém', cfg, { ...pf, funrural_retem: false }, true],
    ['sem financeiro', cfg, pf, false],
    ['sem fornecedor', cfg, null, true],
  ])('não retém: %s', (_n, config, fornecedor, gerarFinanceiro) => {
    expect(calcularRetencaoFunrural({ ...base, config, fornecedor, gerarFinanceiro }).valor).toBe(
      0
    );
  });
});
