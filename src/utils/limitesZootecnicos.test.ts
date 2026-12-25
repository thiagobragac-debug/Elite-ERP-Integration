import { describe, expect, it } from 'vitest';
import { REGRAS_POR_ESPECIE } from '../constants/especies';
import {
  avisosDoPasto,
  erroAreaUtil,
  errosDasMetas as errosDasMetasDaEspecie,
  gmdAltoDemais,
  type MetasDoLote,
} from './limitesZootecnicos';

const errosDasMetas = (m: MetasDoLote) => errosDasMetasDaEspecie(m, REGRAS_POR_ESPECIE.bovino);

const bom = {
  peso_entrada: '300',
  peso_alvo: '420',
  gmd_alvo: '1.2',
  meta_rendimento_carcaca: '54',
};

describe('metas do lote', () => {
  it('aceita metas normais e campos vazios ou zerados', () => {
    expect(errosDasMetas({ ...bom, peso_carcaca_alvo: '15.1' })).toEqual([]);
    expect(errosDasMetas({})).toEqual([]);
    expect(errosDasMetas({ peso_entrada: 300, peso_alvo: 0, gmd_alvo: 0 })).toEqual([]);
  });
  it('recusa saída menor que a entrada', () => {
    expect(errosDasMetas({ ...bom, peso_alvo: '250' })[0]).toMatch(/250 kg.*menor.*300 kg/);
  });
  it('saída igual à entrada só vale sem GMD (vaca em manutenção)', () => {
    expect(errosDasMetas({ peso_entrada: 450, peso_alvo: 450 })).toEqual([]);
    expect(errosDasMetas({ peso_entrada: 450, peso_alvo: 450, gmd_alvo: 0.5 })).toHaveLength(1);
  });
  it.each([
    [0.04, 1],
    [0.05, 0],
    [2.5, 0],
    [2.51, 1],
    [9, 1],
  ])('GMD %s: %s erro(s)', (gmd_alvo, n) => expect(errosDasMetas({ gmd_alvo })).toHaveLength(n));
  it('GMD alto avisa sem impedir', () => {
    expect(gmdAltoDemais(2)).toBe(false);
    expect(gmdAltoDemais('2.2')).toBe(true);
  });
  it.each([
    [39, 1],
    [40, 0],
    [65, 0],
    [90, 1],
  ])('rendimento %s%%: %s erro(s)', (r, n) =>
    expect(errosDasMetas({ meta_rendimento_carcaca: r })).toHaveLength(n)
  );
  it('carcaça precisa combinar com peso e rendimento', () => {
    expect(errosDasMetas({ ...bom, peso_carcaca_alvo: 30 })[0]).toMatch(/perto de 15,1 @/);
    expect(errosDasMetas({ peso_alvo: 420, peso_carcaca_alvo: 30 })[0]).toMatch(
      /entre 11,2 e 18,2/
    );
  });
});

describe('área', () => {
  const fazenda = { nome: 'Boa Vista', area_util: 100, area_total: 150 };
  it('soma dos pastos acima da área útil pede confirmação com os números', () => {
    const [a] = avisosDoPasto({ area: 30, capacidadeUaHa: 2, areaOutros: 80, fazenda });
    expect(a).toMatch(/somam 110 ha.*Boa Vista tem 100 ha de área útil \(10 ha a mais\)/);
  });
  it('sem área útil usa a total; sem nenhuma das duas não avisa', () => {
    const p = { area: 30, capacidadeUaHa: 2, areaOutros: 130 };
    expect(avisosDoPasto({ ...p, fazenda: { area_total: 150 } })[0]).toMatch(/área total/);
    expect(avisosDoPasto({ ...p, fazenda: {} })).toEqual([]);
  });
  it('soma exata não avisa; capacidade acima de 10 UA/ha avisa', () => {
    expect(avisosDoPasto({ area: 20, capacidadeUaHa: 10, areaOutros: 80, fazenda })).toEqual([]);
    expect(avisosDoPasto({ area: 1, capacidadeUaHa: 11, areaOutros: 0, fazenda })).toHaveLength(1);
  });
  it('área útil maior que a total é erro', () => {
    expect(erroAreaUtil('100', '120')).toMatch(/120 ha.*100 ha/);
    expect(erroAreaUtil('100', '100')).toBeNull();
    expect(erroAreaUtil('100', '')).toBeNull();
  });
});
