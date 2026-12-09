import { beforeEach, describe, expect, it, vi } from 'vitest';

const chamadas: { tabela: string; select: string; filtros: string[] }[] = [];
let resultados: Record<string, any[]> = {};

vi.mock('./supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const registro = { tabela, select: '', filtros: [] as string[] };
      chamadas.push(registro);
      const builder: any = {};
      builder.select = (s: string) => {
        registro.select = s;
        return builder;
      };
      ['eq', 'neq', 'order'].forEach((m) => {
        builder[m] = (...args: any[]) => {
          registro.filtros.push(`${m}:${args[0]}`);
          return builder;
        };
      });
      builder.range = () => Promise.resolve({ data: resultados[tabela] ?? [], error: null });
      return builder;
    },
  },
}));

import { generateHistoricalSparkline } from './tauze_historical_engine';

describe('generateHistoricalSparkline: nomes reais das colunas', () => {
  beforeEach(() => {
    chamadas.length = 0;
    resultados = {};
  });

  it('rebanho lê baixa_data (não data_saida) e ignora registros excluídos', async () => {
    resultados.animais = [
      { created_at: '2026-01-01T00:00:00Z', baixa_data: null, status: 'ATIVO' },
      { created_at: '2026-01-01T00:00:00Z', baixa_data: '2026-02-01', status: 'ABATIDO' },
    ];
    const pontos = await generateHistoricalSparkline('rebanho', 't1', null, 30);
    const c = chamadas.find((x) => x.tabela === 'animais')!;
    expect(c.select).toBe('created_at, baixa_data, status');
    expect(c.filtros).toContain('neq:status');
    // hoje: o animal baixado já saiu, sobra 1 cabeça
    expect(pontos[pontos.length - 1].value).toBe(1);
  });

  it('caixa lê o extrato bancário: crédito soma e débito subtrai', async () => {
    resultados.movimentos_bancarios = [
      { data: '2026-01-01', tipo: 'CREDITO', valor: 1000 },
      { data: '2026-01-02', tipo: 'DEBITO', valor: 300 },
    ];
    const pontos = await generateHistoricalSparkline('caixa', 't1', null, 30);
    const c = chamadas.find((x) => x.tabela === 'movimentos_bancarios')!;
    expect(c.select).toBe('data, tipo, valor');
    expect(chamadas.some((x) => x.tabela === 'contas_receber')).toBe(false);
    expect(pontos[pontos.length - 1].value).toBe(700);
  });
});
