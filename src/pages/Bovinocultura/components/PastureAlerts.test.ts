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
    // REB-33: só alerta quando o pasto tem intervalo de adubação configurado
    expect(chaves([{ ...base, data_ultima_fertilizacao: antiga }])).not.toContain('adubacao');
    expect(
      chaves([{ ...base, intervalo_adubacao_dias: 90, data_ultima_fertilizacao: antiga }])
    ).toContain('adubacao');
    expect(chaves([{ ...base, data_ultima_fertilizacao: dataRelativa(-30) }])).not.toContain(
      'adubacao'
    );
    expect(
      chaves([
        {
          ...base,
          status: 'em_reforma',
          intervalo_adubacao_dias: 90,
          data_ultima_fertilizacao: antiga,
        },
      ])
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

  describe('manejo avançado', () => {
    const seca = new Date(2026, 6, 15); // julho
    const aguas = new Date(2026, 11, 15); // dezembro

    it('acusa lotação acima da capacidade da seca sem ser superlotação', () => {
      const pasto = { ...base, ua_alocada: 8, cabecas_alocadas: 8 }; // total 10 UA; seca 6 UA
      expect(buildPastureAlerts([pasto], seca).map((a) => a.key)).toEqual(['acima-da-seca']);
      expect(buildPastureAlerts([pasto], aguas)).toEqual([]);
    });

    it('não duplica: superlotação já cobre o excesso', () => {
      const pasto = { ...base, ua_alocada: 12, cabecas_alocadas: 12 };
      expect(buildPastureAlerts([pasto], seca).map((a) => a.key)).toEqual(['superlotacao']);
    });

    it('acusa degradação moderada/severa, mas não leve nem em reforma', () => {
      expect(
        buildPastureAlerts([{ ...base, nivel_degradacao: 3 }], aguas).map((a) => a.key)
      ).toEqual(['degradacao']);
      expect(buildPastureAlerts([{ ...base, nivel_degradacao: 2 }], aguas)).toEqual([]);
      expect(
        buildPastureAlerts([{ ...base, status: 'em_reforma', nivel_degradacao: 4 }], aguas)
      ).toEqual([]);
    });

    it('acusa o dia de mover o gado e a véspera da troca, só com animais dentro', () => {
      const rot = {
        ...base,
        sistema_pastejo: 'Rotacionado',
        num_piquetes: 4,
        dias_ocupacao: 3,
        data_inicio_rotacao: '2026-12-12', // 15/12 é o dia 3: o gado entra hoje no piquete 2
        cabecas_alocadas: 5,
        ua_alocada: 2,
      };
      const alertas = buildPastureAlerts([rot], aguas);
      expect(alertas.map((a) => a.key)).toEqual(['troca-piquete']);
      expect(alertas[0].itens[0].detalhe).toMatch(/piquete 2\/4 hoje/);
      const vespera = { ...rot, data_inicio_rotacao: '2026-12-13' }; // dia 2: última noite
      expect(buildPastureAlerts([vespera], aguas)[0].itens[0].detalhe).toMatch(/troca amanhã/);
      expect(buildPastureAlerts([{ ...rot, cabecas_alocadas: 0 }], aguas)).toEqual([]);
    });
  });
});
