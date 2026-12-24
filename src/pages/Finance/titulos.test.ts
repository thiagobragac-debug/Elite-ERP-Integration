import { describe, it, expect } from 'vitest';
import {
  validarTitulo,
  montarPayloadTitulo,
  traduzirErroFinanceiro,
  estaBaixado,
  estaEmAberto,
  diasParaVencer,
  temBaixaParcial,
} from './titulos';

const base = { description: 'Ração', value: '1500.50', dueDate: '2026-12-20' };

describe('validarTitulo', () => {
  it('aceita um lançamento completo', () => {
    expect(validarTitulo(base, 'payable')).toEqual([]);
  });
  it('exige descrição, valor positivo e vencimento', () => {
    expect(validarTitulo({ description: ' ', value: '', dueDate: '' }, 'payable')).toHaveLength(3);
    expect(validarTitulo({ ...base, value: '-5' }, 'payable')).toContain(
      'Informe um valor maior que zero.'
    );
    expect(validarTitulo({ ...base, value: '0' }, 'receivable')).toContain(
      'Informe um valor maior que zero.'
    );
  });
  it('rejeita vencimento absurdo', () => {
    expect(validarTitulo({ ...base, dueDate: '1990-01-01' }, 'payable')[0]).toMatch(
      /fora de um intervalo/
    );
  });
  it('já pago exige conta e data não futura', () => {
    expect(validarTitulo({ ...base, jaBaixado: true }, 'payable')).toHaveLength(2);
    expect(
      validarTitulo(
        { ...base, jaBaixado: true, contaBancariaId: 'c', dataBaixa: '2099-01-01' },
        'payable'
      )[0]
    ).toMatch(/futura/);
    expect(
      validarTitulo(
        { ...base, jaBaixado: true, contaBancariaId: 'c', dataBaixa: '2026-01-01' },
        'payable'
      )
    ).toEqual([]);
  });
  it('na edição não cobra os campos de baixa', () => {
    expect(validarTitulo({ ...base, jaBaixado: true }, 'payable', true)).toEqual([]);
  });
});

describe('montarPayloadTitulo', () => {
  it('usa as colunas reais e o id da categoria', () => {
    const p = montarPayloadTitulo(
      {
        ...base,
        category: 'uuid-cat',
        entityId: 'uuid-forn',
        paymentMethod: 'PIX',
        documentNumber: ' NF 9 ',
      },
      'payable'
    ) as any;
    expect(p).toMatchObject({
      descricao: 'Ração',
      valor_total: 1500.5,
      categoria_id: 'uuid-cat',
      fornecedor_id: 'uuid-forn',
      metodo_pagamento: 'PIX',
      documento: 'NF 9',
    });
    expect(p.status).toBeUndefined(); // a situação nunca vem do formulário
  });
  it('a receber usa cliente e forma de recebimento', () => {
    const p = montarPayloadTitulo(
      { ...base, entityId: 'uuid-cli', paymentMethod: 'Boleto' },
      'receivable'
    ) as any;
    expect(p).toMatchObject({ cliente_id: 'uuid-cli', metodo_recebimento: 'Boleto' });
    expect(p.fornecedor_id).toBeUndefined();
  });
});

describe('traduzirErroFinanceiro', () => {
  it('traduz os erros do servidor', () => {
    expect(traduzirErroFinanceiro({ message: 'PERIOD_CLOSED' })).toMatch(/período contábil/);
    expect(traduzirErroFinanceiro({ message: 'TITULO_BAIXADO: x' })).toMatch(/Estorne/);
    expect(
      traduzirErroFinanceiro({
        message: 'PERIOD_CLOSED: o mês 11/2026 está fechado. Reabra o período em Administração.',
      })
    ).toMatch(/mês 11\/2026 está fechado/);
    expect(traduzirErroFinanceiro({ message: 'TITULO_COM_ADIANTAMENTO: x' })).toMatch(
      /Estorne a compensação/
    );
    expect(traduzirErroFinanceiro({ code: '42501', message: 'x' })).toMatch(/permissão/);
    // alçada do servidor usa 42501, mas a mensagem certa é a de aprovação pendente
    expect(
      traduzirErroFinanceiro({
        code: '42501',
        message: 'Este título aguarda aprovação (ou foi rejeitado) e não pode ser baixado.',
      })
    ).toMatch(/aguarda aprovação para registrar o pagamento/);
    expect(
      traduzirErroFinanceiro({
        code: '42501',
        message: 'TITULO_RECUSADO: este título foi recusado na aprovação e não pode ser pago.',
      })
    ).toMatch(/foi recusado na aprovação/);
    expect(
      traduzirErroFinanceiro({ message: 'O título "X" está pago e não pode ser baixado.' })
    ).toMatch(/está pago/);
  });
});

describe('situação do título', () => {
  it('distingue baixado de em aberto', () => {
    expect(estaBaixado('PAGO')).toBe(true);
    expect(estaBaixado('RECEBIDO')).toBe(true);
    expect(estaEmAberto('PENDENTE')).toBe(true);
    expect(estaEmAberto('CANCELADO')).toBe(false);
  });
  it('dias para vencer usa a data local', () => {
    const hoje = new Date();
    const p = (n: number) => String(n).padStart(2, '0');
    const iso = `${hoje.getFullYear()}-${p(hoje.getMonth() + 1)}-${p(hoje.getDate())}`;
    expect(diasParaVencer(iso)).toBe(0);
    expect(diasParaVencer(null)).toBeNull();
  });
});

describe('baixa parcial (FIN-04)', () => {
  it('título pendente com dinheiro já baixado permite estornar a última baixa', () => {
    expect(temBaixaParcial({ status: 'PENDENTE', valor_baixado: 4000 })).toBe(true);
    expect(temBaixaParcial({ status: 'PENDENTE', valor_baixado: null })).toBe(false);
    expect(temBaixaParcial({ status: 'PAGO', valor_baixado: 10000 })).toBe(false);
  });
  it('traduz o erro de título com baixa', () => {
    expect(traduzirErroFinanceiro(new Error('TITULO_COM_BAIXA: x'))).toMatch(/Estorne as baixas/);
  });
});
