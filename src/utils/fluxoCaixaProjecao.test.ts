import { describe, expect, it } from 'vitest';
import {
  calcularSaldoProjetado,
  hojeBrasilia,
  inicioDoPeriodo,
  resumirPorPeriodo,
  somarDias,
  type LinhaFluxo,
} from './fluxoCaixaProjecao';

const pagar = (
  id: string,
  date: string,
  amount: number,
  extra: Partial<LinhaFluxo> = {}
): LinhaFluxo => ({
  id,
  date,
  amount,
  type: 'outflow',
  status: 'pending',
  ...extra,
});

describe('calcularSaldoProjetado (FIN-02)', () => {
  it('30 títulos de R$ 1.000, um por dia a partir de amanhã, saldo de R$ 10.000: negativo a partir do 11º dia', () => {
    const hoje = '2026-12-09';
    const linhas = Array.from({ length: 30 }, (_, i) =>
      pagar(`t${i + 1}`, somarDias(hoje, i + 1), 1000)
    );
    const r = calcularSaldoProjetado(linhas, 10000);
    expect(r).toHaveLength(30);
    expect(r[9].runningBalance).toBe(0); // 10º dia: zera
    expect(r[10].runningBalance).toBe(-1000); // 11º dia: negativo
    expect(r[29].runningBalance).toBe(-20000);
    expect(r.slice(0, 10).every((l) => (l.runningBalance as number) >= 0)).toBe(true);
    expect(r.slice(10).every((l) => (l.runningBalance as number) < 0)).toBe(true);
  });

  it('título vencido pesa no dia de hoje (ordem) e não na data antiga', () => {
    const linhas: LinhaFluxo[] = [
      pagar('futuro', '2026-12-12', 100),
      pagar('vencido', '2026-11-20', 500, { ordem: '2026-12-09' }),
      { id: 'receber', date: '2026-12-10', amount: 200, type: 'inflow', status: 'pending' },
    ];
    const r = calcularSaldoProjetado(linhas, 1000);
    expect(r.map((l) => l.id)).toEqual(['vencido', 'receber', 'futuro']);
    expect(r.map((l) => l.runningBalance)).toEqual([500, 700, 600]);
  });

  it('linha já realizada não entra no saldo (já está no saldo da conta)', () => {
    const r = calcularSaldoProjetado(
      [pagar('pago', '2026-12-01', 900, { status: 'paid' }), pagar('aberto', '2026-12-15', 100)],
      1000
    );
    expect(r.find((l) => l.id === 'pago')?.runningBalance).toBeNull();
    expect(r.find((l) => l.id === 'aberto')?.runningBalance).toBe(900);
  });

  it('no mesmo dia a saída vem antes da entrada (cenário prudente)', () => {
    const r = calcularSaldoProjetado(
      [
        { id: 'e', date: '2026-12-10', amount: 500, type: 'inflow', status: 'pending' },
        pagar('s', '2026-12-10', 800),
      ],
      100
    );
    expect(r.map((l) => l.id)).toEqual(['s', 'e']);
    expect(r[0].runningBalance).toBe(-700);
    expect(r[1].runningBalance).toBe(-200);
  });
});

describe('resumirPorPeriodo', () => {
  it('agrupa por semana (segunda a domingo) e marca o primeiro período negativo', () => {
    const hoje = '2026-12-09'; // quarta
    const linhas = Array.from({ length: 30 }, (_, i) =>
      pagar(`t${i}`, somarDias(hoje, i + 1), 1000)
    );
    const r = resumirPorPeriodo(linhas, 10000, 'semana');
    expect(r[0].inicio).toBe('2026-12-07');
    expect(r[0].saidas).toBe(4000); // 10, 11, 12, 13/12
    expect(r[0].saldoFinal).toBe(6000);
    expect(r.filter((p) => p.primeiroNegativo)).toHaveLength(1);
    const primeiro = r.find((p) => p.primeiroNegativo)!;
    expect(primeiro.inicio).toBe('2026-12-14');
    expect(primeiro.saldoFinal).toBe(-1000);
    expect(r.every((p) => (p.negativo ? p.saldoFinal < 0 : p.saldoFinal >= 0))).toBe(true);
  });

  it('agrupa por mês e ignora linhas já realizadas', () => {
    const r = resumirPorPeriodo(
      [
        pagar('a', '2026-12-20', 300),
        { id: 'b', date: '2027-01-05', amount: 1000, type: 'inflow', status: 'pending' },
        pagar('c', '2026-12-02', 999, { status: 'paid' }),
      ],
      500,
      'mes'
    );
    expect(r).toEqual([
      {
        inicio: '2026-12-01',
        entradas: 0,
        saidas: 300,
        saldoFinal: 200,
        negativo: false,
        primeiroNegativo: false,
      },
      {
        inicio: '2027-01-01',
        entradas: 1000,
        saidas: 0,
        saldoFinal: 1200,
        negativo: false,
        primeiroNegativo: false,
      },
    ]);
  });
});

describe('datas', () => {
  it('inicioDoPeriodo e somarDias não dependem do fuso', () => {
    expect(inicioDoPeriodo('2026-12-13', 'semana')).toBe('2026-12-07'); // domingo
    expect(inicioDoPeriodo('2026-12-14', 'semana')).toBe('2026-12-14'); // segunda
    expect(inicioDoPeriodo('2026-12-31', 'mes')).toBe('2026-12-01');
    expect(somarDias('2026-12-31', 1)).toBe('2027-01-01');
    expect(somarDias('2026-03-01', -1)).toBe('2026-02-28');
  });

  it('hojeBrasilia usa o dia de Brasília (02:00 UTC ainda é o dia anterior)', () => {
    expect(hojeBrasilia(new Date('2026-12-10T02:00:00Z'))).toBe('2026-12-09');
    expect(hojeBrasilia(new Date('2026-12-10T12:00:00Z'))).toBe('2026-12-10');
  });
});
