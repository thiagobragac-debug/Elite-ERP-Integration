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

  it('REP-13: os limites dos alertas vêm da configuração da fazenda', () => {
    const eventos = [ev('t1', 'a1', 'Palpação', 'Vazia', '2026-10-01')];
    expect(analisarCiclo(eventos, gestacao, HOJE).alertas).toHaveLength(1);
    expect(
      analisarCiclo(eventos, gestacao, HOJE, true, { vaziaSemCobertura: 200 }).alertas
    ).toHaveLength(0);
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

  it('REP-17: fora da estação de monta (alertarSemRecobertura=false) não gera "sem recobertura"', () => {
    const r = analisarCiclo(
      [ev('t1', 'a1', 'Palpação', 'Vazia', '2026-10-01')],
      gestacao,
      HOJE,
      false
    );
    expect(r.alertas).toHaveLength(0);
  });

  it('toque duvidoso sem resposta pede re-toque; some quando o novo toque decide', () => {
    const base = [
      ev('c1', 'a1', 'IATF', null, '2026-10-01'),
      ev('d1', 'a1', 'Palpação', 'Duvidosa', '2026-11-05'),
    ];
    const r = analisarCiclo(base, gestacao, HOJE);
    expect(r.alertas.map((a) => a.tipo)).toEqual(['RETOQUE']);
    const depois = analisarCiclo(
      [...base, ev('d2', 'a1', 'Palpação', 'Prenha', '2026-11-25')],
      gestacao,
      HOJE
    );
    expect(depois.alertas.map((a) => a.tipo)).not.toContain('RETOQUE');
  });
});

describe('FILTRO_CATEGORIA_TOURO', () => {
  it('aceita Touro, Reprodutor e categoria vazia', async () => {
    const { FILTRO_CATEGORIA_TOURO } = await import('./reproducao');
    expect(FILTRO_CATEGORIA_TOURO).toContain('categoria.ilike.Touro%');
    expect(FILTRO_CATEGORIA_TOURO).toContain('categoria.ilike.Reprodutor%');
    expect(FILTRO_CATEGORIA_TOURO).toContain('categoria.is.null');
    expect(FILTRO_CATEGORIA_TOURO).toContain('categoria.ilike.Garanhão%');
  });
});
