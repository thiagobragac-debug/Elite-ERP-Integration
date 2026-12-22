import { describe, it, expect, vi, beforeEach } from 'vitest';
import { apropriarNota } from './apropriacaoNota';

const rpc = vi.fn();
let tabelas: Record<string, unknown[]> = {};

vi.mock('../../../lib/supabase', () => {
  const consulta = (tabela: string) => {
    const q: any = {
      then: (ok: (r: unknown) => unknown) => ok({ data: tabelas[tabela], error: null }),
    };
    for (const m of ['select', 'eq', 'is', 'in', 'not', 'or', 'update']) {
      q[m] = () => q;
    }
    return q;
  };
  return { supabase: { from: consulta, rpc: (...a: unknown[]) => rpc(...a) } };
});

describe('apropriarNota em um pasto', () => {
  beforeEach(() => {
    rpc.mockReset().mockResolvedValue({ error: null });
  });

  it('rateia cada título pelas cabeças dos lotes que estão no pasto', async () => {
    tabelas = {
      contas_pagar: [{ id: 't1' }, { id: 't2' }],
      animais: [{ lote_id: 'a' }, { lote_id: 'a' }, { lote_id: 'a' }, { lote_id: 'b' }],
    };
    expect(await apropriarNota('n1', 'pasto:p1')).toBeNull();
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(rpc).toHaveBeenCalledWith('financeiro_ratear_titulo', {
      p_tipo: 'PAGAR',
      p_id: 't1',
      p_rateio: [
        { lote_id: 'a', percentual: 75 },
        { lote_id: 'b', percentual: 25 },
      ],
      p_criterio: 'CABECAS',
    });
  });

  it('não rateia quando o pasto está sem animais de lote', async () => {
    tabelas = { contas_pagar: [{ id: 't1' }], animais: [] };
    expect(await apropriarNota('n1', 'pasto:p1')).toBe('não há animais com lote neste pasto');
    expect(rpc).not.toHaveBeenCalled();
  });
});
