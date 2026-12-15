import { describe, expect, it } from 'vitest';
import { indicadorPorNome, interpretarPlanilha, lerDataPlanilha } from './importarCotacoes';

const HOJE = '2026-12-15';

describe('planilha de preços do cliente', () => {
  it('formato com uma linha por preço', () => {
    const r = interpretarPlanilha(
      [
        ['Data', 'Indicador', 'Preço'],
        ['14/12/2026', 'Boi gordo', 'R$ 312,50'],
        ['2026-12-14', 'Bezerro MS', '3.100,00'],
      ],
      HOJE
    );
    expect(r.rejeitadas).toEqual([]);
    expect(r.cotacoes).toEqual([
      { indicator: 'boi_gordo_cepea', date: '2026-12-14', value: 312.5 },
      { indicator: 'bezerro_ms_cepea', date: '2026-12-14', value: 3100 },
    ]);
  });
  it('formato com uma coluna por indicador pula célula vazia', () => {
    const r = interpretarPlanilha(
      [
        ['Dia', 'Boi Gordo', 'Milho'],
        [46370, 310, ''],
      ],
      HOJE
    );
    expect(r.cotacoes).toEqual([{ indicator: 'boi_gordo_cepea', date: '2026-12-14', value: 310 }]);
  });
  it('recusa com a linha e o motivo, sem perder as boas', () => {
    const r = interpretarPlanilha(
      [
        ['data', 'indicador', 'valor'],
        ['31/02/2026', 'boi gordo', '300'],
        ['16/12/2026', 'boi gordo', '300'],
        ['14/12/2026', 'bezerro', '3000'],
        ['14/12/2026', 'boi gordo', '31250'],
        ['14/12/2026', 'boi gordo', '300'],
        ['14/12/2026', 'boi gordo', '301'],
        ['', '', ''],
      ],
      HOJE
    );
    expect(r.cotacoes).toHaveLength(1);
    expect(r.rejeitadas.map((x) => x.linha)).toEqual([2, 3, 4, 5, 7]);
  });
  it('cabeçalho desconhecido explica o formato', () => {
    const r = interpretarPlanilha([['a', 'b']], HOJE);
    expect(r.rejeitadas[0].motivo).toContain('data, indicador, valor');
  });
  it('nomes e datas', () => {
    expect(indicadorPorNome('Bezerro (São Paulo)')).toBe('bezerro_sp_cepea');
    expect(indicadorPorNome('soja')).toBeNull();
    expect(lerDataPlanilha('1/2/26')).toBe('2026-02-01');
    expect(lerDataPlanilha('ontem')).toBeNull();
  });
});
