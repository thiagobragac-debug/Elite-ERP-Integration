import { describe, it, expect } from 'vitest';
import { buildPastureAlerts } from './PastureAlerts';

/** 'YYYY-MM-DD' de hoje deslocado em `dias` (data local). */
function dataRelativa(dias: number): string {
  const d = new Date();
  d.setDate(d.getDate() + dias);
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${d.getFullYear()}-${mm}-${dd}`;
}

const base = {
  id: 'p1',
  nome: 'Pasto 1',
  area: 10,
  capacidade_ua: 1,
  status: 'grazing',
  cabecas_alocadas: 0,
  ua_alocada: 0,
};

const chaves = (pastos: any[]) => buildPastureAlerts(pastos).map((a) => a.key);

describe('buildPastureAlerts', () => {
  it('não gera alerta para pasto saudável', () => {
    expect(buildPastureAlerts([{ ...base, ua_alocada: 5, cabecas_alocadas: 5 }])).toEqual([]);
  });

  it('detecta superlotação só acima de 100% da capacidade', () => {
    expect(chaves([{ ...base, ua_alocada: 10 }])).toEqual([]);
    expect(chaves([{ ...base, ua_alocada: 10.5 }])).toEqual(['superlotacao']);
  });

  it('não acusa superlotação em pasto sem área', () => {
    expect(chaves([{ ...base, area: 0, ua_alocada: 3 }])).toEqual([]);
  });

  it('detecta carência terminando em até 3 dias, mas não a distante', () => {
    expect(chaves([{ ...base, carencia_ate: dataRelativa(2) }])).toContain('carencia-fim');
    expect(chaves([{ ...base, carencia_ate: dataRelativa(10) }])).not.toContain('carencia-fim');
  });

  it('detecta adubação vencida acima de 90 dias, exceto em reforma', () => {
    const antiga = dataRelativa(-120);
    expect(chaves([{ ...base, data_ultima_fertilizacao: antiga }])).toContain('adubacao');
    expect(chaves([{ ...base, data_ultima_fertilizacao: dataRelativa(-30) }])).not.toContain(
      'adubacao'
    );
    expect(
      chaves([{ ...base, status: 'em_reforma', data_ultima_fertilizacao: antiga }])
    ).not.toContain('adubacao');
  });

  it('detecta descanso e reforma com animais dentro', () => {
    expect(chaves([{ ...base, status: 'resting', cabecas_alocadas: 2 }])).toEqual([
      'descanso-com-gado',
    ]);
    expect(chaves([{ ...base, status: 'em_reforma', cabecas_alocadas: 1 }])).toEqual([
      'reforma-com-gado',
    ]);
    expect(chaves([{ ...base, status: 'resting', cabecas_alocadas: 0 }])).toEqual([]);
  });

  it('agrupa vários pastos no mesmo alerta e mostra o detalhe', () => {
    const alertas = buildPastureAlerts([
      { ...base, id: 'a', nome: 'A', ua_alocada: 12 },
      { ...base, id: 'b', nome: 'B', ua_alocada: 20 },
    ]);
    expect(alertas).toHaveLength(1);
    expect(alertas[0].itens.map((i) => i.nome)).toEqual(['A', 'B']);
    expect(alertas[0].itens[0].detalhe).toBe('12.0 / 10.0 UA');
  });
});
