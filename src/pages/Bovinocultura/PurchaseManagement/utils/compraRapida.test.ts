import { describe, expect, it } from 'vitest';
import { dividirSexoNaRapida, faltaCampoDaRapida, semNumeroDaEtapa } from './purchaseRules';

const vazio = {
  quantidade_cabecas: '',
  categoria_predominante: '',
  qtd_machos: '',
  qtd_femeas: '',
};

describe('divisão por sexo na compra rápida', () => {
  it('boi entra tudo macho e vaca tudo fêmea, em qualquer ordem de preenchimento', () => {
    const a = dividirSexoNaRapida(dividirSexoNaRapida(vazio, { categoria_predominante: 'Boi' }), {
      quantidade_cabecas: '40',
    });
    expect(a).toMatchObject({ qtd_machos: '40', qtd_femeas: '0' });
    const b = dividirSexoNaRapida(a, { categoria_predominante: 'Vaca' });
    expect(b).toMatchObject({ qtd_machos: '0', qtd_femeas: '40' });
  });

  it('bezerro não é adivinhado: fica em branco até a pessoa dizer', () => {
    const f = dividirSexoNaRapida(vazio, {
      quantidade_cabecas: '50',
      categoria_predominante: 'Bezerro',
    });
    expect(f).toMatchObject({ qtd_machos: '', qtd_femeas: '' });
    expect(dividirSexoNaRapida(f, { qtd_machos: '30' })).toMatchObject({
      qtd_machos: '30',
      qtd_femeas: '20',
    });
  });

  it('o que a pessoa digitou não é trocado pela sugestão, e as fêmeas acompanham a quantidade', () => {
    const f = { ...vazio, quantidade_cabecas: '50', qtd_machos: '30', qtd_femeas: '20' };
    expect(dividirSexoNaRapida(f, { categoria_predominante: 'Boi' })).toMatchObject({
      qtd_machos: '30',
      qtd_femeas: '20',
    });
    expect(dividirSexoNaRapida(f, { quantidade_cabecas: '60' }).qtd_femeas).toBe('30');
  });
});

describe('erro da compra rápida', () => {
  const ok = {
    ...vazio,
    fornecedor_id: 'p',
    data_compra: '2026-12-24',
    quantidade_cabecas: '10',
    qtd_machos: '10',
    qtd_femeas: '0',
    valor_total: '30000',
    desm_mode: 'media',
    integracao_financeira: 'new',
    forma_pagamento: 'prazo',
    data_primeiro_vencimento: '2027-01-24',
  };
  it('sabe se o que falta está à vista ou em "Mais detalhes"', () => {
    expect(faltaCampoDaRapida(ok)).toBe(false);
    expect(faltaCampoDaRapida({ ...ok, valor_total: '' })).toBe(true);
    expect(faltaCampoDaRapida({ ...ok, qtd_machos: '' })).toBe(true);
    expect(faltaCampoDaRapida({ ...ok, data_primeiro_vencimento: '' })).toBe(true);
  });
  it('a mensagem não cita etapa que não existe na tela', () => {
    expect(semNumeroDaEtapa('Selecione um fornecedor (Etapa 1).')).toBe('Selecione um fornecedor.');
    expect(semNumeroDaEtapa('Informe a quantidade de cabeças (mínimo 1) na Etapa 2.')).toBe(
      'Informe a quantidade de cabeças (mínimo 1).'
    );
  });
});
