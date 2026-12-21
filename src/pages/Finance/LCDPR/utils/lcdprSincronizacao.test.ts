import { describe, expect, it } from 'vitest';
import { planejarSincronizacao, planoTemDiferencas, resumoDoPlano } from './lcdprSincronizacao';

const linha = (id: string, extra: Record<string, unknown> = {}) => ({
  id: `l-${id}`,
  origem: 'CONTAS_PAGAR',
  origem_id: id,
  ano_calendario: 2026,
  data_lancamento: '2026-03-10',
  valor: 100,
  num_documento: null,
  tipo_documento: 6,
  descricao: `lanc ${id}`,
  ...extra,
});

describe('sincronização do LCDPR com o Financeiro', () => {
  it('importar, estornar a baixa e importar de novo: o lançamento aparece como sem baixa correspondente', () => {
    const existentes = [linha('b1'), linha('b2')];
    const desejados = [linha('b1')]; // b2 foi estornada: o Financeiro não a devolve mais
    const plano = planejarSincronizacao({ ano: 2026, existentes, desejados });
    expect(plano.orfaos.map((o) => o.origem_id)).toEqual(['b2']);
    expect(plano.iguais).toBe(1);
    expect(resumoDoPlano(plano)).toContain('1 lançamento(s) sem baixa correspondente');
  });

  it('data ou valor corrigido no Financeiro vira divergente e o patch traz só o que mudou', () => {
    const plano = planejarSincronizacao({
      ano: 2026,
      existentes: [linha('b1')],
      desejados: [linha('b1', { data_lancamento: '2026-03-12', valor: 90 })],
    });
    expect(plano.divergentes).toHaveLength(1);
    expect(plano.divergentes[0].campos).toEqual(['data', 'valor']);
    expect(plano.divergentes[0].patch).toEqual({ data_lancamento: '2026-03-12', valor: 90 });
  });

  it('número e tipo do documento preenchidos pelo Financeiro entram; conta e participante editados à mão ficam', () => {
    const plano = planejarSincronizacao({
      ano: 2026,
      existentes: [linha('b1', { cod_conta_bancaria: '001', nome_participante: 'Editado' })],
      desejados: [
        linha('b1', { num_documento: '880002/1', tipo_documento: 1, cod_conta_bancaria: '999' }),
      ],
    });
    expect(plano.divergentes[0].patch).toEqual({ num_documento: '880002/1', tipo_documento: 1 });
  });

  it('lançamento manual e de outro tipo de origem nunca é tocado', () => {
    const plano = planejarSincronizacao({
      ano: 2026,
      existentes: [
        { ...linha('m1'), origem: 'MANUAL', origem_id: null },
        linha('x', { origem: 'OUTRA' }),
      ],
      desejados: [],
    });
    expect(plano.orfaos).toHaveLength(0);
    expect(planoTemDiferencas(plano)).toBe(false);
  });

  it('baixa que mudou de ano: é órfã no ano antigo e divergente (ano) no novo', () => {
    const existentes = [linha('b1', { ano_calendario: 2025, data_lancamento: '2025-12-30' })];
    const noAnoAntigo = planejarSincronizacao({ ano: 2025, existentes, desejados: [] });
    expect(noAnoAntigo.orfaos).toHaveLength(1);
    const noAnoNovo = planejarSincronizacao({
      ano: 2026,
      existentes,
      desejados: [linha('b1', { data_lancamento: '2026-01-02' })],
    });
    expect(noAnoNovo.divergentes[0].patch).toMatchObject({ ano_calendario: 2026 });
  });

  it('o que está no Financeiro e não no livro é novo', () => {
    const plano = planejarSincronizacao({ ano: 2026, existentes: [], desejados: [linha('n1')] });
    expect(plano.novos).toHaveLength(1);
  });
});

describe('chave de sincronização = origem + origem_id (retenção do comprador)', () => {
  it('receita e despesa de retenção do mesmo título não se confundem', () => {
    const existente = {
      id: 'e1',
      origem: 'CONTAS_RECEBER',
      origem_id: 'b1',
      ano_calendario: 2026,
      data_lancamento: '2026-06-10',
      valor: 98500,
      num_documento: null,
      tipo_documento: 1,
    };
    const receita = { ...existente, id: undefined, valor: 100000 };
    const retencao = {
      ...receita,
      origem: 'RETENCAO_VENDA',
      tipo: 'D',
      valor: 1500,
    };
    const plano = planejarSincronizacao({
      ano: 2026,
      existentes: [existente],
      desejados: [receita, retencao],
    });
    expect(plano.divergentes).toHaveLength(1);
    expect(plano.divergentes[0].patch.valor).toBe(100000);
    expect(plano.novos).toHaveLength(1);
    expect(plano.novos[0].origem).toBe('RETENCAO_VENDA');
    expect(plano.orfaos).toHaveLength(0);
  });
});
