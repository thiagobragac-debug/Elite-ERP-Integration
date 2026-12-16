import { describe, it, expect } from 'vitest';
import { linhasExportacaoTratos, periodoPadraoTratos } from './tratosHistorico';

describe('periodoPadraoTratos', () => {
  it('7 dias terminando hoje, contando o próprio dia', () => {
    expect(periodoPadraoTratos('2026-12-16')).toEqual({ ini: '2026-12-10', fim: '2026-12-16' });
  });
  it('atravessa a virada do mês e do ano', () => {
    expect(periodoPadraoTratos('2027-01-03', 7).ini).toBe('2026-12-28');
    expect(periodoPadraoTratos('2026-03-02', 7).ini).toBe('2026-02-24');
  });
});

describe('linhasExportacaoTratos', () => {
  it('monta data BR, kg, valor e valor por cabeça', () => {
    const [l] = linhasExportacaoTratos([
      {
        data_consumo: '2026-11-05',
        quantidade_kg: '1000',
        valor_total_consumido: 2500,
        animais_count: 4,
        dietas: { nome: 'Ração' },
        lotes: { nome: 'Lote 1' },
        depositos: { nome: 'Silo' },
        numero_trato: 2,
        horario: '15:30',
        previsto_kg: 1100,
        sobra_kg: 50,
      },
    ]);
    expect(l).toMatchObject({
      Data: '05/11/2026',
      Trato: '2',
      Horario: '15:30',
      Dieta: 'Ração',
      Lote_ou_Animal: 'Lote 1',
      Cabecas: '4',
      Deposito: 'Silo',
      Fornecido_kg: '1000,0',
      Previsto_kg: '1100,0',
      Sobra_kg: '50,0',
      Valor_R$: '2500,00',
      Valor_por_cabeca_R$: '625,00',
    });
  });
  it('trato de animal único usa o brinco; sem previsto e sem sobra ficam em branco', () => {
    const [l] = linhasExportacaoTratos([
      {
        data_consumo: '2026-11-05',
        quantidade_kg: 10,
        valor_total_consumido: 20,
        animais: { brinco: 'B-1' },
      },
    ]);
    expect(l.Lote_ou_Animal).toBe('B-1');
    expect(l.Previsto_kg).toBe('');
    expect(l.Sobra_kg).toBe('');
    expect(l.Cabecas).toBe('1');
  });
  it('a soma dos kg das linhas é a do histórico filtrado', () => {
    const linhas = linhasExportacaoTratos([
      { data_consumo: '2026-11-01', quantidade_kg: 400, valor_total_consumido: 0 },
      { data_consumo: '2026-11-02', quantidade_kg: 600.5, valor_total_consumido: 0 },
    ]);
    const soma = linhas.reduce((s, x) => s + Number(x.Fornecido_kg.replace(',', '.')), 0);
    expect(soma).toBeCloseTo(1000.5, 1);
  });
});
