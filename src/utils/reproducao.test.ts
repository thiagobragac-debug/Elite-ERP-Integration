import { describe, it, expect } from 'vitest';
import { analisarCiclo, classificarEvento, type EventoReproBase } from './reproducao';

const gestacao = (raca?: string | null) => (raca === 'Nelore' ? 290 : 283);
const animal = { brinco: '1', raca: 'Nelore' };
const ev = (
  id: string,
  animal_id: string,
  tipo_evento: string,
  resultado: string | null,
  data_evento: string,
  extra: Partial<EventoReproBase> = {}
): EventoReproBase => ({
  id,
  animal_id,
  tipo_evento,
  resultado,
  data_evento,
  animais: animal,
  ...extra,
});

describe('classificarEvento', () => {
  it('só toque Prenha/Vazia e parto/aborto são conclusivos', () => {
    expect(classificarEvento(ev('1', 'a', 'Palpação', 'Prenha', '2026-01-01'))).toBe('PRENHA');
    expect(classificarEvento(ev('2', 'a', 'Palpação', 'Vazia', '2026-01-01'))).toBe('VAZIA');
    expect(classificarEvento(ev('3', 'a', 'Palpação', 'Duvidosa', '2026-01-01'))).toBeNull();
    expect(classificarEvento(ev('4', 'a', 'Parto', 'Aborto', '2026-01-01'))).toBe('ABORTO');
    expect(classificarEvento(ev('5', 'a', 'Parto', 'Normal', '2026-01-01'))).toBe('PARTO');
    expect(classificarEvento(ev('6', 'a', 'IATF', 'P4', '2026-01-01'))).toBeNull();
  });
});

describe('analisarCiclo', () => {
  it('o parto encerra a gestação; sem parto ela fica ativa', () => {
    const r = analisarCiclo(
      [
        ev('t1', 'a1', 'Palpação', 'Prenha', '2026-03-01', { data_cobertura: '2026-01-10' }),
        ev('p1', 'a1', 'Parto', 'Normal', '2026-10-25'),
        ev('t2', 'a2', 'Palpação', 'Prenha', '2026-08-01', { dias_gestacao: 60 }),
      ],
      gestacao,
      '2026-12-06'
    );
    expect(r.porEvento.get('t1')?.situacao).toBe('PARTO');
    expect(r.porEvento.get('t1')?.dataDesfecho).toBe('2026-10-25');
    expect(r.ativas.map((a) => a.id)).toEqual(['t2']);
  });

  it('concepção = toque − dias de gestação; previsão usa a gestação da raça', () => {
    const r = analisarCiclo(
      [ev('t', 'a', 'Palpação', 'Prenha', '2026-08-01', { dias_gestacao: 60 })],
      gestacao,
      '2026-12-06'
    );
    const info = r.porEvento.get('t');
    expect(info?.previsaoParto?.toISOString().slice(0, 10)).toBe('2027-03-19'); // 2026-06-02 + 290
    expect(info?.concepcaoEstimada).toBe(false);
  });

  it('data_cobertura gravada tem prioridade; previsão vencida marca atraso', () => {
    const r = analisarCiclo(
      [ev('t', 'a', 'Palpação', 'Prenha', '2026-01-05', { data_cobertura: '2025-12-01' })],
      gestacao,
      '2026-12-06'
    );
    expect(r.ativas[0].atrasada).toBe(true);
    expect(r.ativas[0].progressoGestacao).toBe(100);
  });

  it('sem cobertura nem dias, a data do toque é só estimativa', () => {
    const r = analisarCiclo(
      [ev('t', 'a', 'Palpação', 'Prenha', '2026-08-01')],
      gestacao,
      '2026-12-06'
    );
    expect(r.porEvento.get('t')?.concepcaoEstimada).toBe(true);
  });

  it('aborto e toque vazio posteriores encerram a gestação', () => {
    const r = analisarCiclo(
      [
        ev('t1', 'a1', 'Palpação', 'Prenha', '2026-02-01', { dias_gestacao: 40 }),
        ev('p1', 'a1', 'Parto', 'Aborto', '2026-04-01'),
        ev('t2', 'a2', 'Palpação', 'Prenha', '2026-02-01'),
        ev('t3', 'a2', 'Palpação', 'Vazia', '2026-03-15'),
      ],
      gestacao,
      '2026-12-06'
    );
    expect(r.porEvento.get('t1')?.situacao).toBe('ABORTO');
    expect(r.porEvento.get('t2')?.situacao).toBe('REVERTIDA');
    expect(r.ativas).toHaveLength(0);
    expect(r.vazias).toBe(1); // a2 terminou Vazia; a1 terminou em aborto (não conta)
  });

  it('intervalo entre partos ignora aborto e exige 2 partos da mesma matriz', () => {
    const r = analisarCiclo(
      [
        ev('p1', 'a', 'Parto', 'Normal', '2024-10-01'),
        ev('p2', 'a', 'Parto', 'Normal', '2025-10-06'),
        ev('p3', 'b', 'Parto', 'Normal', '2025-10-06'),
      ],
      gestacao,
      '2026-12-06'
    );
    expect(r.intervaloEntrePartos).toEqual({ dias: 370, amostra: 1 });
  });
});

describe('analisarCiclo — cobertura anterior e alertas de manejo', () => {
  const HOJE = '2026-12-06';

  it('sem data_cobertura nem dias, usa a última IATF/Monta antes do toque (não é estimada)', () => {
    const r = analisarCiclo(
      [
        ev('i1', 'a1', 'IATF', null, '2026-08-28'),
        ev('t1', 'a1', 'Palpação', 'Prenha', '2026-10-07'),
      ],
      gestacao,
      HOJE
    );
    const info = r.porEvento.get('t1');
    expect(info?.concepcaoEstimada).toBe(false);
    expect(info?.diasGestacao).toBe(100);
  });

  it('sem nenhuma cobertura anterior, a concepção é estimada pela data do toque', () => {
    const r = analisarCiclo([ev('t1', 'a1', 'Palpação', 'Prenha', '2026-10-07')], gestacao, HOJE);
    expect(r.porEvento.get('t1')?.concepcaoEstimada).toBe(true);
  });

  it('cobertura há 30+ dias sem toque gera "diagnóstico pendente"', () => {
    const r = analisarCiclo([ev('i1', 'a1', 'IATF', null, '2026-10-20')], gestacao, HOJE);
    expect(r.alertas.map((a) => a.tipo)).toEqual(['DIAGNOSTICO_PENDENTE']);
    expect(r.alertas[0].dias).toBe(47);
  });

  it('gestação com previsão vencida gera "parto atrasado"; faltando ≤15 dias, "parto próximo"', () => {
    const atrasada = analisarCiclo(
      [ev('t1', 'a1', 'Palpação', 'Prenha', '2025-12-01', { data_cobertura: '2025-10-20' })],
      gestacao,
      HOJE
    );
    expect(atrasada.alertas.map((a) => a.tipo)).toEqual(['PARTO_ATRASADO']);

    const proxima = analisarCiclo(
      [ev('t1', 'a1', 'Palpação', 'Prenha', '2026-04-10', { data_cobertura: '2026-03-01' })],
      gestacao,
      HOJE
    );
    expect(proxima.alertas.map((a) => a.tipo)).toEqual(['PARTO_PROXIMO']);
  });

  it('vazia há +21 dias e pós-parto há +60 dias, sem nova cobertura, geram "sem recobertura"', () => {
    const vazia = analisarCiclo(
      [ev('t1', 'a1', 'Palpação', 'Vazia', '2026-10-01')],
      gestacao,
      HOJE
    );
    expect(vazia.alertas.map((a) => a.tipo)).toEqual(['SEM_RECOBERTURA']);

    const recente = analisarCiclo(
      [ev('p1', 'a1', 'Parto', 'Normal', '2026-10-15')],
      gestacao,
      HOJE
    );
    expect(recente.alertas).toHaveLength(0);

    const antigo = analisarCiclo([ev('p1', 'a1', 'Parto', 'Normal', '2026-08-15')], gestacao, HOJE);
    expect(antigo.alertas.map((a) => a.tipo)).toEqual(['SEM_RECOBERTURA']);
  });
});

describe('indicadoresEstacao', () => {
  const janela = { data_inicio: '2026-09-01', data_fim: '2026-11-30' };
  const hoje = new Date(2026, 11, 8); // 08/12/2026
  const cob = (animal: string, tipo: 'IATF' | 'Monta', data: string) => ({
    animal_id: animal,
    tipo_evento: tipo,
    data_evento: data,
    status: 'completed',
  });
  const toque = (animal: string, resultado: string, data: string) => ({
    animal_id: animal,
    tipo_evento: 'Palpação',
    resultado,
    data_evento: data,
  });

  it('conta expostas, prenhas, vazias e sem diagnóstico, por método', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const r = indicadoresEstacao(
      [
        cob('A', 'IATF', '2026-09-10'),
        toque('A', 'Prenha', '2026-10-15'),
        cob('B', 'IATF', '2026-09-12'),
        toque('B', 'Vazia', '2026-10-20'),
        cob('C', 'Monta', '2026-10-01'),
        toque('C', 'Prenha', '2026-11-20'),
        cob('D', 'Monta', '2026-10-05'), // sem toque, já passou de 30 dias
      ],
      janela,
      hoje
    );
    expect(r.situacao).toBe('ENCERRADA');
    expect(r).toMatchObject({
      expostas: 4,
      prenhas: 2,
      vazias: 1,
      semDiagnostico: 1,
      aguardandoDiagnostico: 0,
    });
    expect(r.iatf).toEqual({ expostas: 2, prenhas: 1 });
    expect(r.monta).toEqual({ expostas: 2, prenhas: 1 });
    expect(r.taxaPrenhezPct).toBeCloseTo(50, 6);
  });

  it('cobertura recente fica "aguardando" e fora da taxa', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const r = indicadoresEstacao(
      [
        cob('A', 'IATF', '2026-11-25'),
        cob('B', 'IATF', '2026-09-10'),
        toque('B', 'Prenha', '2026-10-20'),
      ],
      janela,
      hoje
    );
    expect(r.aguardandoDiagnostico).toBe(1);
    expect(r.taxaPrenhezPct).toBeCloseTo(100, 6);
  });

  it('só enxerga coberturas dentro da janela e usa a última da matriz', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const r = indicadoresEstacao(
      [
        cob('A', 'IATF', '2026-08-20'), // antes da estação: ignorada
        cob('B', 'IATF', '2026-09-05'),
        cob('B', 'Monta', '2026-10-05'), // a última vale
        toque('B', 'Prenha', '2026-11-15'),
        { ...cob('C', 'IATF', '2026-09-20'), status: 'scheduled' }, // não concluída
      ],
      janela,
      hoje
    );
    expect(r.expostas).toBe(1);
    expect(r.monta).toEqual({ expostas: 1, prenhas: 1 });
    expect(r.iatf.expostas).toBe(0);
  });

  it('toque anterior à cobertura da estação não conta; o último toque decide', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const r = indicadoresEstacao(
      [
        toque('A', 'Prenha', '2026-08-01'), // de outro ciclo
        cob('A', 'IATF', '2026-09-10'),
        toque('A', 'Prenha', '2026-10-15'),
        toque('A', 'Vazia', '2026-11-20'), // perdeu depois
      ],
      janela,
      hoje
    );
    expect(r).toMatchObject({ expostas: 1, prenhas: 0, vazias: 1 });
  });

  it('vaca vazia na estação encerrada não vira prenha pelo toque da estação seguinte (REP-01)', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const anterior = { data_inicio: '2025-09-01', data_fim: '2025-11-30' };
    const eventos = [
      cob('M', 'IATF', '2025-09-10'),
      toque('M', 'Vazia', '2025-10-20'),
      cob('M', 'IATF', '2026-09-10'), // estação seguinte
      toque('M', 'Prenha', '2026-11-01'),
    ];
    const r = indicadoresEstacao(eventos, anterior, hoje);
    expect(r).toMatchObject({ expostas: 1, prenhas: 0, vazias: 1 });
    // E na estação nova a mesma matriz é prenha.
    expect(indicadoresEstacao(eventos, janela, hoje)).toMatchObject({ expostas: 1, prenhas: 1 });
  });

  it('toque depois da próxima cobertura (mesmo dentro dos 150 dias) é da estação seguinte', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const anterior = { data_inicio: '2025-09-01', data_fim: '2025-11-30' };
    const r = indicadoresEstacao(
      [
        cob('M', 'IATF', '2025-09-10'),
        cob('M', 'IATF', '2026-01-15'), // recobertura depois do fim da estação
        toque('M', 'Prenha', '2026-03-20'), // dentro dos 150 dias, mas após a recobertura
      ],
      anterior,
      hoje
    );
    expect(r).toMatchObject({ expostas: 1, prenhas: 0, semDiagnostico: 1 });
  });

  it('toque no mesmo dia da cobertura não conta; no dia seguinte conta', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const mesmoDia = indicadoresEstacao(
      [cob('A', 'IATF', '2026-09-10'), toque('A', 'Prenha', '2026-09-10')],
      janela,
      hoje
    );
    expect(mesmoDia).toMatchObject({ prenhas: 0, semDiagnostico: 1 });
    const diaSeguinte = indicadoresEstacao(
      [cob('A', 'IATF', '2026-09-10'), toque('A', 'Prenha', '2026-09-11')],
      janela,
      hoje
    );
    expect(diaSeguinte.prenhas).toBe(1);
  });

  it('conta todas as matrizes quando há mais de 1.000 eventos na janela (REP-01)', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    const eventos: ReturnType<typeof cob>[] = [];
    for (let i = 0; i < 1500; i++) {
      eventos.push(cob(`V${i}`, 'IATF', '2026-09-10'));
      eventos.push(toque(`V${i}`, i % 3 === 0 ? 'Vazia' : 'Prenha', '2026-10-20'));
    }
    const r = indicadoresEstacao(eventos, janela, hoje);
    expect(r.expostas).toBe(1500);
    expect(r.vazias).toBe(500);
    expect(r.prenhas).toBe(1000);
    expect(r.taxaPrenhezPct).toBeCloseTo(66.6667, 3);
  });

  it('situação da estação e janela inválida', async () => {
    const { indicadoresEstacao } = await import('./reproducao');
    expect(indicadoresEstacao([], janela, new Date(2026, 7, 1)).situacao).toBe('FUTURA');
    expect(indicadoresEstacao([], janela, new Date(2026, 9, 1)).situacao).toBe('EM_ANDAMENTO');
    expect(indicadoresEstacao([], { data_inicio: 'x', data_fim: 'y' }, hoje).expostas).toBe(0);
    expect(indicadoresEstacao([], janela, hoje).taxaPrenhezPct).toBeNull();
  });
});
