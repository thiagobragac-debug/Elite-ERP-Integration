import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { chaveNFeValida, parseNFeXML } from './parseNFeXML';
import { resolverUnidadeXml } from './xmlUnidade';

/**
 * COM-16: fixtures de NF-e modelo 55 (layout 4.00 da SEFAZ, chave com dígito verificador válido).
 * São montadas à mão, não vêm de um fornecedor real: falta rodar com um XML real quando houver um.
 */
const ler = (nome: string) =>
  parseNFeXML(readFileSync(resolve(__dirname, '__fixtures__/nfe', nome), 'utf8'));
const CNPJ_TENANT = '98765432000110';

describe('fixtures de NF-e (COM-16)', () => {
  it('item em saco: SC vira kg pela embalagem cadastrada ou pela tabela de unidades', () => {
    const r = ler('nfe-saco-milho.xml');
    expect(chaveNFeValida(r.chNFe)).toBe(true);
    expect(r.cStat).toBe('100');
    expect(r.dest?.CNPJ).toBe(CNPJ_TENANT);
    const i = r.itens[0];
    expect([i.uCom, i.qCom, i.vUnCom, i.vProd]).toEqual(['SC', 40, 65, 2600]);
    expect(r.duplicatas).toEqual([{ nDup: '001', dVenc: '2027-01-09', vDup: 2600 }]);
    // embalagem "Saco 60 kg" cadastrada: 40 SC = 2400 kg
    const emb = resolverUnidadeXml(i.uCom, 'kg', [
      { id: 'e1', descricao: 'Saco 60 kg', fator: 60 },
    ]);
    expect(emb).toMatchObject({ embalagem_id: 'e1', embalagem_fator: 60 });
    expect(i.qCom * (emb.embalagem_fator as number)).toBe(2400);
    // sem embalagem cadastrada, SC não tem fator na tabela: o usuário precisa informar
    expect(resolverUnidadeXml(i.uCom, 'kg', [])).toEqual({ pendente: true });
  });

  it('grupo rastro: dois lotes dividem o item e somam o valor', () => {
    const r = ler('nfe-vacina-rastro.xml');
    expect(chaveNFeValida(r.chNFe)).toBe(true);
    expect(r.itens.map((i) => [i.lote, i.validade, i.qCom, i.vProd])).toEqual([
      ['L2026A', '2027-06-30', 60, 1500],
      ['L2026B', '2027-07-31', 40, 1000],
    ]);
    expect(r.itens.reduce((s, i) => s + i.vProd, 0)).toBe(2500);
  });

  it('nota destinada a outro CNPJ: o destinatário difere do tenant', () => {
    const r = ler('nfe-outro-destinatario.xml');
    expect(chaveNFeValida(r.chNFe)).toBe(true);
    expect(r.dest?.CNPJ).toBe('11222333000181');
    expect(r.dest?.CNPJ).not.toBe(CNPJ_TENANT);
  });

  it('IPI e ICMS-ST: lê os valores do item e do total', () => {
    const r = ler('nfe-ipi-st.xml');
    expect(chaveNFeValida(r.chNFe)).toBe(true);
    expect(r.impostos).toMatchObject({ vIPI: 100, vST: 60 });
    expect(r.itens[0].impostos).toMatchObject({ vIPI: 100, vST: 60 });
    expect(r.vNF).toBe(1160);
  });
});
