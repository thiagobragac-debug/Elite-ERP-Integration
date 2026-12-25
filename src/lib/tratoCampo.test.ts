import { describe, expect, it } from 'vitest';
import type { CochoDia, CochoLote } from '../utils/cocho';
import type { OfflineJob } from './offlineJobs';
import {
  comTratosGuardados,
  dietaDeHoje,
  erroDoTrato,
  insumosEmFalta,
  montarTrato,
  tratoDaVez,
  type DietaDoCampo,
} from './tratoCampo';
import { comPastoGuardado, loteInteiroNoPasto } from './moverPastoCampo';

const lote = (numeros: number[] = []): CochoLote => ({
  lote_id: 'l1',
  nome: 'Curral 1',
  confinado: true,
  cabecas: 10,
  peso_medio: 400,
  base: {
    data: '2026-12-24',
    dieta_id: 'd1',
    fornecido_kg: 200,
    sobra_kg: null,
    cabecas: 10,
    tratos: 2,
    tratos_no_dia: 2,
  },
  leitura: { data: '2026-12-25', nota: 0, ajuste_pct: 5 },
  leitura_do_dia: null,
  em_manejo_de_cocho: true,
  hoje: {
    tratos: numeros.length,
    numeros,
    previsto_kg: null,
    fornecido_kg: 0,
    fornecido_com_previsto_kg: null,
  },
  ultimo_trato: null,
});
const dieta: DietaDoCampo = {
  id: 'd1',
  nome: 'Engorda',
  ingredientes: [
    { produto_id: 'milho', nome: 'Milho', quantidade: 75 },
    { produto_id: 'soja', nome: 'Soja', quantidade: 25 },
  ],
};
const montar = (l: CochoLote, d = dieta) =>
  montarTrato({
    lote: l,
    dieta: d,
    depositoId: 'dep',
    kg: 100,
    data: '2026-12-25',
    horario: '08:00',
    observacao: '',
  });

describe('trato pelo Campo', () => {
  it('previsto segue o cocho e se divide pelos tratos do dia; insumos na proporção da mistura', () => {
    const t = montar(lote());
    expect(t).toMatchObject({ numero_trato: 1, tratos_no_dia: 2, previsto_kg: 105 });
    expect(t.insumos.map((i) => i.quantidade)).toEqual([75, 25]);
    expect(t.insumos.every((i) => i.deposito_id === 'dep')).toBe(true);
    expect(tratoDaVez(lote([1]), dieta).numero).toBe(2);
  });

  it('sal mineral não tem número de trato', () => {
    const sal = { ...dieta, tipo: 'Sal Mineral', consumo_esperado: 100 };
    expect(montar(lote(), sal)).toMatchObject({
      numero_trato: null,
      tratos_no_dia: null,
      previsto_kg: 1,
    });
  });

  it('o trato guardado sem sinal conta: o próximo é o 2º', () => {
    const quadro = { data: '2026-12-25', resumo: {}, lotes: [lote()] } as unknown as CochoDia;
    const job = (state: string) =>
      ({
        kind: 'nutricao_trato',
        state,
        payload: { payloads: [montar(lote())] },
      }) as unknown as OfflineJob;
    expect(comTratosGuardados(quadro, [job('pending')]).lotes[0].hoje.numeros).toEqual([1]);
    // recusado pelo servidor não aconteceu
    expect(comTratosGuardados(quadro, [job('rejected')]).lotes[0].hoje.numeros).toEqual([]);
  });

  it('a dieta do dia é a do plano do confinamento; sem plano, a do último trato', () => {
    const plano = {
      lote_id: 'l1',
      data_inicio: '2026-12-20',
      plano_dietas: [
        { dieta_id: 'adapta', do_dia: 1, ate_dia: 5 },
        { dieta_id: 'final', do_dia: 6, ate_dia: null },
      ],
    };
    expect(dietaDeHoje('l1', '2026-12-24', [plano], 'x')).toBe('adapta');
    expect(dietaDeHoje('l1', '2026-12-25', [plano], 'x')).toBe('final');
    expect(dietaDeHoje('l2', '2026-12-25', [plano], 'x')).toBe('x');
  });

  it('diz o que impede: vigência, mistura vazia, insumo sem produto, quilos, 6 tratos', () => {
    const erro = (d: DietaDoCampo | null, kg = 100, l = lote()) =>
      erroDoTrato({ lote: l, dieta: d, depositoId: 'dep', kg, data: '2026-12-25' });
    expect(erro(dieta)).toBeNull();
    expect(erro(null)).toMatch(/dieta/);
    expect(erro({ ...dieta, vigencia_bloqueante: true, data_vigencia: '2027-01-02' })).toMatch(
      /02\/01\/2027/
    );
    expect(erro({ ...dieta, ingredientes: [] })).toMatch(/não tem ingredientes/);
    expect(erro({ ...dieta, ingredientes: [{ quantidade: 1 }] })).toMatch(/sem produto/);
    expect(erro(dieta, 0)).toMatch(/quilos/);
    expect(erro(dieta, 100, lote([1, 2, 3, 4, 5, 6]))).toMatch(/6 tratos/);
  });

  it('falta de insumo é conferida em quilos; unidade sem conversão fica para o servidor', () => {
    const falta = insumosEmFalta(dieta, 100, { milho: 2, soja: 1 }, { milho: 30, soja: null });
    expect(falta).toEqual([{ nome: 'Milho', saldoKg: 60, precisaKg: 75 }]);
  });
});

describe('troca de pasto pelo Campo', () => {
  const a = (id: string, lote_id: string, pasto_id: string) => ({ id, lote_id, pasto_id });
  const doPasto = [a('1', 'l1', 'p1'), a('2', 'l1', 'p1'), a('3', 'l2', 'p1')];
  const lotes = [
    { id: 'l1', nome: 'A', pasto_id: 'p1' },
    { id: 'l2', nome: 'B', pasto_id: 'outro' },
  ];

  it('só é troca de lote com o lote inteiro e só ele', () => {
    expect(loteInteiroNoPasto(doPasto.slice(0, 2), doPasto, lotes, 'p1')?.id).toBe('l1');
    expect(loteInteiroNoPasto(doPasto.slice(0, 1), doPasto, lotes, 'p1')).toBeNull();
    expect(loteInteiroNoPasto(doPasto, doPasto, lotes, 'p1')).toBeNull();
    expect(loteInteiroNoPasto([doPasto[2]], doPasto, lotes, 'p1')).toBeNull();
  });

  it('a troca guardada no aparelho já aparece na lista', () => {
    const jobs = [
      { kind: 'mover_pasto_lote', state: 'pending', payload: { loteId: 'l1', pastoDestino: 'p2' } },
      {
        kind: 'mover_pasto_animais',
        state: 'pending',
        payload: { animalIds: ['3'], pastoDestino: 'p3' },
      },
    ] as unknown as OfflineJob[];
    expect(comPastoGuardado(doPasto, jobs).map((x) => x.pasto_id)).toEqual(['p2', 'p2', 'p3']);
  });
});
