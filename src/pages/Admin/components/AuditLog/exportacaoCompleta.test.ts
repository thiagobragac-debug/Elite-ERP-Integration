import { beforeEach, describe, expect, it, vi } from 'vitest';

const { fetchReportDataById } = vi.hoisted(() => ({ fetchReportDataById: vi.fn() }));
vi.mock('../../../../hooks/useReportData', () => ({
  fetchReportDataById,
  LIMITE_EXPORTACAO: 10000,
  useReportData: vi.fn(),
}));

import { buscarAuditoriaCompleta } from './useAuditLogs';

const filtros = {
  action: 'DELETE',
  module: 'ALL',
  user: '',
  dateStart: '2026-12-01',
  dateEnd: '',
  search: 'boi',
};

describe('exportação da auditoria', () => {
  beforeEach(() => fetchReportDataById.mockReset());

  it('traz todas as páginas do filtro, não só a aberta', async () => {
    fetchReportDataById.mockImplementation(async (_id, _t, _f, page: number, size: number) => ({
      data: Array.from(
        { length: Math.max(0, Math.min(size, 450 - (page - 1) * size)) },
        (_, i) => ({
          id: (page - 1) * size + i,
        })
      ),
      totalCount: 450,
    }));
    const r = await buscarAuditoriaCompleta('t1', filtros);
    expect(r.data).toHaveLength(450);
    expect(r.truncado).toBe(false);
    expect(fetchReportDataById).toHaveBeenLastCalledWith(
      'audit-logs',
      't1',
      undefined,
      3,
      200,
      filtros
    );
  });

  it('se uma página falha, não entrega arquivo pela metade', async () => {
    fetchReportDataById.mockImplementation(async (_id, _t, _f, page: number, size: number) =>
      page === 1
        ? { data: Array.from({ length: size }, (_, i) => ({ id: i })), totalCount: 450 }
        : { data: [], totalCount: 0, error: 'falhou' }
    );
    const r = await buscarAuditoriaCompleta('t1', filtros);
    expect(r.data).toEqual([]);
    expect(r.error).toBe('falhou');
  });
});
