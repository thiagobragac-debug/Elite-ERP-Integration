import { describe, it, expect } from 'vitest';
import { montarPayloadsMovimentacao, camposDeSaida } from './movimentacaoEstoque';
import { traduzErroEstoque } from './estoqueErros';

const farm = { id: 'f1', tenantId: 't1' };
const base = {
  tipo: 'out',
  data_movimentacao: '2027-01-10',
  motivo: 'Consumo Interno',
  origem_destino: 'Consumo Interno',
  responsavel: 'João',
  items: [{ produto_id: 'p1', deposito_id: 'd1', quantidade: '20' }],
};

describe('PCT-24 saída com destino (EST-07)', () => {
  it('grava centro de custo, máquina e quem retirou', () => {
    const r: any = montarPayloadsMovimentacao(
      { ...base, centro_custo: 'frota', maquina_id: 'm1', sub_centro_custo: 'Trator X' },
      farm
    );
    expect(r.payloads[0]).toMatchObject({
      tipo: 'SAIDA',
      motivo: 'Consumo Interno',
      centro_custo: 'frota',
      maquina_id: 'm1',
      pasto_id: null,
      retirado_por: 'João',
    });
  });
  it('pasto só vale no centro de custo pasto', () => {
    expect(
      camposDeSaida({ centro_custo: 'lavoura', pasto_id: 'x', maquina_id: 'y' })
    ).toMatchObject({
      maquina_id: null,
      pasto_id: null,
    });
    expect(camposDeSaida({ centro_custo: 'pasto', pasto_id: 'x' }).pasto_id).toBe('x');
  });
  it('recusa consumo interno sem centro de custo e saída sem quem retirou', () => {
    expect(montarPayloadsMovimentacao({ ...base }, farm)).toHaveProperty('erro');
    const semQuem: any = montarPayloadsMovimentacao(
      { ...base, centro_custo: 'infra', responsavel: '  ' },
      farm
    );
    expect(semQuem.erro).toMatch(/retirou/);
  });
  it('entrada não leva campos de saída', () => {
    const r: any = montarPayloadsMovimentacao(
      {
        ...base,
        tipo: 'in',
        items: [{ produto_id: 'p1', deposito_id: 'd1', quantidade: '5', valor_unitario: '3' }],
      },
      farm
    );
    expect(r.payloads[0].centro_custo).toBeUndefined();
  });
  it('traduz as mensagens novas', () => {
    expect(traduzErroEstoque('LOTE_OBRIGATORIO: informe o lote e a validade de "X".')).toBe(
      'informe o lote e a validade de "X".'
    );
    expect(traduzErroEstoque('AUTOAPROVACAO: x')).toMatch(/próprio inventário/);
  });
});

describe('PCT-34 (estoque): mensagens e regras de tela', () => {
  it('traduz período fechado com o mês', () => {
    const msg = traduzErroEstoque(
      'PERIOD_CLOSED: o mês 10/2026 está fechado. Reabra o período em Administração para alterar este lançamento.'
    );
    expect(msg).toContain('10/2026');
  });
  it('traduz data retroativa, depósito com histórico e duplicidade', () => {
    expect(
      traduzErroEstoque(
        'DATA_RETROATIVA: lançamentos com mais de 5 dias de atraso precisam de um aprovador.'
      )
    ).toContain('5 dias');
    expect(traduzErroEstoque('DEPOSITO_COM_HISTORICO: x')).toContain('mudar de fazenda');
    expect(
      traduzErroEstoque('duplicate key value violates unique constraint "ux_produtos_nome_tenant"')
    ).toContain('esse nome');
  });
});
