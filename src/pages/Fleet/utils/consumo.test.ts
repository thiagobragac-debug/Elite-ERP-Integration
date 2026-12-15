import { describe, expect, it } from 'vitest';
import {
  analisarConsumo,
  analisarFrota,
  classificarConsumo,
  consumoMedio,
  desvioConsumo,
  faixasDaMaquina,
  mediana,
  previaConsumo,
  trechoPorAbastecimento,
  trechosDeConsumo,
  type LancamentoConsumo,
} from './consumo';

const lanc = (
  id: string,
  data: string,
  medidor: number | null,
  litros: number,
  cheio: boolean
): LancamentoConsumo => ({
  id,
  data,
  valor_medidor: medidor,
  litros,
  tanque_cheio: cheio,
  created_at: `${data}T08:00:00Z`,
});

describe('trechosDeConsumo — tanque cheio a tanque cheio', () => {
  it('trator: cheio (1.000 h) → parcial 50 L → cheio 150 L (1.020 h) dá 10 L/h, não 7,5', () => {
    const t = trechosDeConsumo(
      [
        lanc('a', '2026-11-01', 1000, 300, true),
        lanc('b', '2026-11-05', 1010, 50, false),
        lanc('c', '2026-11-10', 1020, 150, true),
      ],
      false
    );
    expect(t).toHaveLength(1);
    expect(t[0].litros).toBe(200);
    expect(t[0].distancia).toBe(20);
    expect(t[0].consumo).toBeCloseTo(10, 6);
    expect(t[0].fimId).toBe('c');
  });

  it('caminhão: cheio a 100.000 km → cheio a 100.440 km com 200 L dá 2,2 km/L', () => {
    const t = trechosDeConsumo(
      [lanc('a', '2026-11-01', 100000, 400, true), lanc('b', '2026-11-20', 100440, 200, true)],
      true
    );
    expect(t).toHaveLength(1);
    expect(t[0].consumo).toBeCloseTo(2.2, 6);
  });

  it('o litro do primeiro cheio não entra (ele repôs o gasto de antes da leitura)', () => {
    const t = trechosDeConsumo(
      [lanc('a', '2026-11-01', 1000, 999, true), lanc('b', '2026-11-05', 1010, 100, true)],
      false
    );
    expect(t[0].litros).toBe(100);
  });

  it('ignora a ordem de chegada e ordena por data, leitura e criação', () => {
    const t = trechosDeConsumo(
      [lanc('c', '2026-11-10', 1020, 150, true), lanc('a', '2026-11-01', 1000, 300, true)],
      false
    );
    expect(t).toHaveLength(1);
    expect(t[0].consumo).toBeCloseTo(7.5, 6);
  });

  it('abastecimento sem tanque cheio ou sem leitura não fecha trecho', () => {
    expect(
      trechosDeConsumo(
        [lanc('a', '2026-11-01', 1000, 100, true), lanc('b', '2026-11-05', 1010, 100, false)],
        false
      )
    ).toEqual([]);
    expect(
      trechosDeConsumo(
        [lanc('a', '2026-11-01', 1000, 100, true), lanc('b', '2026-11-05', null, 100, true)],
        false
      )
    ).toEqual([]);
  });

  it('distância zero ou negativa descarta o trecho, mas o cheio vira novo ponto de partida', () => {
    const t = trechosDeConsumo(
      [
        lanc('a', '2026-11-01', 1000, 100, true),
        lanc('b', '2026-11-05', 1000, 100, true),
        lanc('c', '2026-11-10', 1020, 100, true),
      ],
      false
    );
    expect(t).toHaveLength(1);
    expect(t[0].fimId).toBe('c');
    expect(t[0].litros).toBe(100);
    expect(t[0].distancia).toBe(20);
  });

  it('parcial sem leitura entre dois cheios entra na soma dos litros', () => {
    const t = trechosDeConsumo(
      [
        lanc('a', '2026-11-01', 1000, 100, true),
        lanc('b', '2026-11-03', null, 40, false),
        lanc('c', '2026-11-10', 1010, 60, true),
      ],
      false
    );
    expect(t[0].litros).toBe(100);
    expect(t[0].consumo).toBeCloseTo(10, 6);
  });
});

describe('consumoMedio — nunca média de médias', () => {
  it('trator: 100 L em 10 h e 300 L em 20 h = 400 ÷ 30 = 13,33 L/h (a média das médias daria 20)', () => {
    const t = trechosDeConsumo(
      [
        lanc('a', '2026-11-01', 1000, 0, true),
        lanc('b', '2026-11-05', 1010, 100, true),
        lanc('c', '2026-11-10', 1030, 300, true),
      ],
      false
    );
    expect(consumoMedio(t, false)).toBeCloseTo(400 / 30, 6);
  });

  it('caminhão: soma km ÷ soma litros', () => {
    const t = trechosDeConsumo(
      [
        lanc('a', '2026-11-01', 1000, 0, true),
        lanc('b', '2026-11-05', 1300, 100, true), // 3,0 km/L
        lanc('c', '2026-11-10', 1700, 200, true), // 2,0 km/L
      ],
      true
    );
    expect(consumoMedio(t, true)).toBeCloseTo(700 / 300, 6);
  });

  it('sem trecho devolve null', () => {
    expect(consumoMedio([], false)).toBeNull();
  });
});

describe('desvio e faixas', () => {
  it('L/h acima da meta é pior; km/L abaixo da meta é pior', () => {
    expect(desvioConsumo(12, 10, false)).toBe(20);
    expect(desvioConsumo(2.2, 3, true)).toBeCloseTo(26.67, 2);
    expect(desvioConsumo(9, 10, false)).toBe(-10);
  });

  it('até 10% dentro do esperado, 10–20% atenção, acima de 20% consumo alto', () => {
    const f = faixasDaMaquina(null);
    expect(f).toEqual({ atencao: 10, alto: 20 });
    expect(classificarConsumo(10, f)).toBe('NORMAL');
    expect(classificarConsumo(10.01, f)).toBe('ATENCAO');
    expect(classificarConsumo(20, f)).toBe('ATENCAO');
    expect(classificarConsumo(20.01, f)).toBe('ALTO');
    expect(classificarConsumo(-25, f)).toBe('BAIXO');
    expect(classificarConsumo(-15, f)).toBe('NORMAL');
    expect(classificarConsumo(null, f)).toBe('SEM_BASE');
  });

  it('faixas configuradas na máquina valem; valor incoerente volta ao padrão seguro', () => {
    expect(faixasDaMaquina({ consumo_alerta_atencao_pct: 5, consumo_alerta_alto_pct: 8 })).toEqual({
      atencao: 5,
      alto: 8,
    });
    expect(
      faixasDaMaquina({ consumo_alerta_atencao_pct: 30, consumo_alerta_alto_pct: 10 })
    ).toEqual({
      atencao: 30,
      alto: 30,
    });
  });

  it('mediana', () => {
    expect(mediana([3, 1, 2])).toBe(2);
    expect(mediana([4, 1, 2, 3])).toBe(2.5);
    expect(mediana([])).toBeNull();
  });
});

describe('analisarConsumo', () => {
  const caminhao = { tipo_medidor: 'Odômetro', consumo_estimado: 3.0 };

  it('caminhão com meta 3,0 km/L e trecho de 2,2 km/L aparece como "consumo alto"', () => {
    const a = analisarConsumo(
      [lanc('a', '2026-11-01', 100000, 400, true), lanc('b', '2026-11-20', 100440, 200, true)],
      caminhao
    );
    expect(a.usaKm).toBe(true);
    expect(a.unidade).toBe('km/L');
    expect(a.media).toBeCloseTo(2.2, 6);
    expect(a.desvio).toBeCloseTo(26.67, 2);
    expect(a.status).toBe('ALTO');
    expect(a.trechos[0].status).toBe('ALTO');
    expect(a.trechos[0].origemReferencia).toBe('META');
  });

  it('trator sem meta: só compara com a mediana depois de 3 trechos anteriores', () => {
    const base = [lanc('0', '2026-10-01', 1000, 0, true)];
    const consumos = [10, 10, 10, 15]; // L/h em trechos de 10 h
    let h = 1000;
    const logs = [...base];
    consumos.forEach((c, i) => {
      h += 10;
      logs.push(lanc(String(i + 1), `2026-10-${String(i + 5).padStart(2, '0')}`, h, c * 10, true));
    });
    const a = analisarConsumo(logs, { tipo_medidor: 'Horímetro' });
    expect(a.trechos).toHaveLength(4);
    expect(a.trechos[0].status).toBe('SEM_BASE');
    expect(a.trechos[2].status).toBe('SEM_BASE');
    // o 4º tem 3 anteriores (mediana 10): 15 L/h = +50%
    expect(a.trechos[3].origemReferencia).toBe('MEDIANA');
    expect(a.trechos[3].referencia).toBe(10);
    expect(a.trechos[3].status).toBe('ALTO');
  });

  it('sem meta e sem trechos suficientes: sem base para comparar', () => {
    const a = analisarConsumo(
      [lanc('a', '2026-11-01', 1000, 0, true), lanc('b', '2026-11-10', 1020, 200, true)],
      { tipo_medidor: 'Horímetro' }
    );
    expect(a.media).toBeCloseTo(10, 6);
    expect(a.status).toBe('SEM_BASE');
  });

  it('faixa mais apertada da máquina muda o alerta', () => {
    const logs = [lanc('a', '2026-11-01', 1000, 0, true), lanc('b', '2026-11-10', 1010, 105, true)];
    const padrao = analisarConsumo(logs, { tipo_medidor: 'Horímetro', consumo_estimado: 10 });
    expect(padrao.status).toBe('NORMAL'); // 10,5 L/h = +5%
    const apertada = analisarConsumo(logs, {
      tipo_medidor: 'Horímetro',
      consumo_estimado: 10,
      consumo_alerta_atencao_pct: 2,
      consumo_alerta_alto_pct: 4,
    });
    expect(apertada.status).toBe('ALTO');
  });
});

describe('analisarFrota / trechoPorAbastecimento', () => {
  it('agrupa por máquina e acha o trecho fechado por cada abastecimento', () => {
    const logs = [
      {
        ...lanc('a', '2026-11-01', 100000, 400, true),
        maquina_id: 'cam',
        maquinas: { tipo_medidor: 'Odômetro', consumo_estimado: 3 },
      },
      {
        ...lanc('b', '2026-11-20', 100440, 200, true),
        maquina_id: 'cam',
        maquinas: { tipo_medidor: 'Odômetro', consumo_estimado: 3 },
      },
      {
        ...lanc('c', '2026-11-01', 1000, 300, true),
        maquina_id: 'tra',
        maquinas: { tipo_medidor: 'Horímetro', consumo_estimado: 10 },
      },
      {
        ...lanc('d', '2026-11-05', 1010, 50, false),
        maquina_id: 'tra',
        maquinas: { tipo_medidor: 'Horímetro', consumo_estimado: 10 },
      },
      {
        ...lanc('e', '2026-11-10', 1020, 150, true),
        maquina_id: 'tra',
        maquinas: { tipo_medidor: 'Horímetro', consumo_estimado: 10 },
      },
    ];
    const analises = analisarFrota(logs);
    expect(analises.get('cam')?.status).toBe('ALTO');
    expect(analises.get('tra')?.media).toBeCloseTo(10, 6);
    expect(analises.get('tra')?.status).toBe('NORMAL');
    const porLog = trechoPorAbastecimento(analises);
    expect(porLog.get('b')?.status).toBe('ALTO');
    expect(porLog.get('e')?.consumo).toBeCloseTo(10, 6);
    expect(porLog.has('a')).toBe(false);
    expect(porLog.has('d')).toBe(false);
  });
});

describe('previaConsumo — aviso ao digitar o abastecimento', () => {
  const caminhao = { tipo_medidor: 'Odômetro', consumo_estimado: 3.0 };
  const hist = [
    lanc('a', '2026-11-01', 100000, 400, true),
    lanc('p', '2026-11-10', 100200, 80, false),
  ];

  it('caminhão: tanque cheio a 100.440 km com 120 L (+80 L do parcial) = 2,2 km/L, consumo alto', () => {
    const p = previaConsumo(
      hist,
      { ...lanc('n', '2026-11-20', 100440, 120, true), id: null },
      caminhao
    );
    expect(p.motivo).toBeNull();
    expect(p.unidade).toBe('km/L');
    expect(p.trecho?.consumo).toBeCloseTo(2.2, 6);
    expect(p.trecho?.status).toBe('ALTO');
  });

  it('trator: cheio (1.000 h) → parcial 50 L → este cheio com 150 L a 1.020 h = 10 L/h, dentro do esperado', () => {
    const t = { tipo_medidor: 'Horímetro', consumo_estimado: 10 };
    const h = [lanc('a', '2026-11-01', 1000, 300, true), lanc('b', '2026-11-05', 1010, 50, false)];
    const p = previaConsumo(h, { ...lanc('n', '2026-11-10', 1020, 150, true), id: null }, t);
    expect(p.trecho?.consumo).toBeCloseTo(10, 6);
    expect(p.trecho?.status).toBe('NORMAL');
  });

  it('sem tanque cheio não mede (e diz por quê)', () => {
    expect(previaConsumo(hist, lanc('n', '2026-11-20', 100440, 120, false), caminhao).motivo).toBe(
      'SEM_CHEIO'
    );
  });

  it('sem leitura do medidor não mede', () => {
    expect(previaConsumo(hist, lanc('n', '2026-11-20', null, 120, true), caminhao).motivo).toBe(
      'SEM_LEITURA'
    );
  });

  it('sem tanque cheio anterior não há trecho', () => {
    const p = previaConsumo(
      [lanc('p', '2026-11-10', 100200, 80, false)],
      lanc('n', '2026-11-20', 100440, 120, true),
      caminhao
    );
    expect(p.motivo).toBe('SEM_TRECHO');
    expect(p.trecho).toBeNull();
  });

  it('ao editar, o próprio registro sai do histórico', () => {
    const h = [...hist, lanc('n', '2026-11-20', 100440, 120, true)];
    const p = previaConsumo(h, lanc('n', '2026-11-20', 100440, 120, true), caminhao);
    expect(p.trecho?.consumo).toBeCloseTo(2.2, 6);
  });
});
