import { beforeEach, describe, expect, it, vi } from 'vitest';
import { supabaseComTeto } from '../../../../test-utils/supabaseComTeto';
import { montarLancamentosImportados } from './lcdprImportacao';
import { planejarSincronizacao } from './lcdprSincronizacao';

const ref = vi.hoisted(() => ({ sb: null as any }));
vi.mock('../../../../lib/supabase', () => ({
  supabase: { from: (t: string) => ref.sb.from(t) },
}));

import { carregarCaixaDoPeriodo } from './caixaDoPeriodo';

const T = 'tenant-1';
const id = (p: string, i: number) => `${p}${String(i).padStart(5, '0')}`;
const dia = (i: number) => `2026-${String((i % 12) + 1).padStart(2, '0')}-15`;

const montar = (tabelas: Record<string, any[]>) => {
  ref.sb = supabaseComTeto(tabelas);
};
const lancamentos = (c: { receber: any[]; pagar: any[] }) =>
  montarLancamentosImportados({
    tenantId: T,
    ano: 2026,
    receber: c.receber,
    pagar: c.pagar,
    parceiros: new Map(),
    codImovelPorFazenda: new Map(),
    jaImportados: new Set(),
  }).linhas;

describe('caixa do período para o LCDPR (FIN-02)', () => {
  beforeEach(() => {
    // 1.200 títulos a pagar quitados, cada um com a sua baixa
    const titulos = Array.from({ length: 1200 }, (_, i) => ({
      id: id('t', i),
      tenant_id: T,
      status: 'PAGO',
      descricao: `Despesa ${i}`,
      valor_total: 100,
      valor_original: 100,
      data_pagamento: `${dia(i)}T15:00:00Z`,
    }));
    montar({
      contas_pagar: titulos,
      contas_receber: [],
      titulos_baixas: titulos.map((t, i) => ({
        id: id('b', i),
        tenant_id: T,
        titulo_tipo: 'PAGAR',
        titulo_id: t.id,
        tipo: 'DINHEIRO',
        estornada: false,
        data: dia(i),
        valor_principal: 100,
        valor_movimento: 100,
      })),
    });
  });

  const ano = { tenantId: T, de: '2026-01-01', ate: '2026-12-31' };

  it('1.200 baixas viram 1.200 lançamentos e a conferência não aponta órfão', async () => {
    const desejados = lancamentos(await carregarCaixaDoPeriodo(ano));
    expect(desejados).toHaveLength(1200);
    expect(desejados.reduce((s, l) => s + Number(l.valor), 0)).toBe(120000);
    // livro já importado: conferir de novo não pode propor apagar nem incluir nada
    const plano = planejarSincronizacao({
      ano: 2026,
      existentes: desejados.map((l, i) => ({ ...l, id: id('l', i) })),
      desejados,
    });
    expect(plano).toMatchObject({ novos: [], divergentes: [], orfaos: [], iguais: 1200 });
  });

  it('título antigo, pago sem baixa registrada, entra inteiro uma vez só', async () => {
    montar({
      contas_pagar: [
        {
          id: 'velho',
          tenant_id: T,
          status: 'PAGO',
          valor_total: 70,
          data_pagamento: '2026-03-10T15:00:00Z',
        },
      ],
      contas_receber: [],
      titulos_baixas: [],
    });
    const c = await carregarCaixaDoPeriodo(ano);
    expect(c.pagar.map((l) => l.id)).toEqual(['velho']);
  });

  it('baixa estornada, compensação e outro cliente ficam de fora', async () => {
    const base = {
      tenant_id: T,
      titulo_tipo: 'PAGAR',
      titulo_id: 'a',
      tipo: 'DINHEIRO',
      estornada: false,
      data: '2026-05-02',
      valor_principal: 10,
      valor_movimento: 10,
    };
    montar({
      contas_pagar: [{ id: 'a', tenant_id: T, status: 'PENDENTE', valor_total: 90 }],
      contas_receber: [],
      titulos_baixas: [
        { ...base, id: '1' },
        { ...base, id: '2', estornada: true },
        { ...base, id: '3', tipo: 'COMPENSACAO' },
        { ...base, id: '4', tenant_id: 'outro' },
        { ...base, id: '5', data: '2027-01-02' },
      ],
    });
    expect((await carregarCaixaDoPeriodo(ano)).pagar.map((l) => l.id)).toEqual(['1']);
  });
});
