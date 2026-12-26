import React from 'react';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const guardarNoAparelho = vi.fn(async (..._a: any[]) => undefined);
vi.mock('../../lib/offlineJobHandlers', () => ({
  erroDeRede: () => true,
  guardarNoAparelho: (...a: unknown[]) => guardarNoAparelho(...a),
}));

const pastos = [
  { id: 'pa', nome: 'Pasto A', area: 10, status: 'EM PASTEJO' },
  { id: 'pb', nome: 'Pasto B', area: 10, status: 'EM PASTEJO' },
];
const animais = [
  { id: 'a1', brinco: '101', lote_id: 'l1', peso_atual: 300, sexo: 'M', categoria: 'Boi' },
  { id: 'a2', brinco: '102', lote_id: 'l1', peso_atual: 300, sexo: 'M', categoria: 'Boi' },
];
const rpc = vi.fn(
  async (..._a: any[]): Promise<any> => ({
    data: null,
    error: { message: 'Failed to fetch' },
  })
);
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: (...a: unknown[]) => rpc(...a),
    from: (tabela: string) => {
      const data =
        tabela === 'pastos'
          ? pastos
          : tabela === 'animais'
            ? animais
            : [{ id: 'l1', nome: 'Lote 1', pasto_id: 'pa' }];
      const q: any = new Proxy(
        {},
        {
          get: (_t, p) =>
            p === 'then'
              ? (ok: (v: unknown) => unknown) => Promise.resolve({ data, error: null }).then(ok)
              : () => q,
        }
      );
      return q;
    },
  },
}));
vi.mock('../../lib/listaComCache', () => ({
  chaveListaCampo: (...p: unknown[]) => p.join(':'),
  copiaMaisRecente: () => null,
  listaComCache: async (_c: string, buscar: () => Promise<any>) => ({
    ...(await buscar()),
    doCache: false,
  }),
}));
vi.mock('../../lib/offlineCache', () => ({ cacheGet: async () => null, cacheSet: async () => {} }));
vi.mock('../../hooks/useFarmFilter', () => {
  const v = { activeFarmId: 'f1', isGlobalMode: false, applyFarmFilter: (q: unknown) => q };
  return { useFarmFilter: () => v };
});
vi.mock('../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ carenciaAdubacaoDias: 30 }),
}));
vi.mock('../../contexts/TenantContext', () => ({ useTenant: () => ({ activeTenantId: 't1' }) }));
vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ user: { id: 'u1' } }) }));
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: async () => true }),
}));
vi.mock('../Layout/SidePanel', () => ({
  SidePanel: (p: { children: React.ReactNode; onSubmit: (e: React.FormEvent) => void }) => (
    <form onSubmit={p.onSubmit}>
      {p.children}
      <button type="submit">enviar</button>
    </form>
  ),
}));
vi.mock('./SearchableSelect', () => ({
  SearchableSelect: (p: {
    value: string;
    onChange: (v: string) => void;
    options: { value: string; label: string }[];
  }) => (
    <select aria-label="motivo" value={p.value} onChange={(e) => p.onChange(e.target.value)}>
      {p.options.map((o) => (
        <option key={o.value} value={o.value}>
          {o.label}
        </option>
      ))}
    </select>
  ),
}));

import { PastureRelocateForm } from './PastureRelocateForm';
import { MOTIVOS_REMANEJAMENTO } from '../../constants/livestock';

const mover = async (brincos: string[]) => {
  render(
    <PastureRelocateForm isOpen onClose={vi.fn()} onSubmit={vi.fn()} initialSourcePastureId="pa" />
  );
  for (const b of brincos) {
    // eslint-disable-next-line no-await-in-loop
    fireEvent.click(await screen.findByText(new RegExp(`#?${b}$`)));
  }
  fireEvent.click(await screen.findByText('Buscar pasto de destino...'));
  fireEvent.click(await screen.findByText('Pasto B'));
  fireEvent.change(screen.getByLabelText('motivo'), {
    target: { value: MOTIVOS_REMANEJAMENTO[0] },
  });
  fireEvent.click(screen.getByText('enviar'));
  await waitFor(() => expect(guardarNoAparelho).toHaveBeenCalledTimes(1));
  return guardarNoAparelho.mock.calls[0] as [string, { chave: string; payload: any }];
};

describe('PastureRelocateForm: troca de pasto sem sinal (G2)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('lote inteiro fica guardado como lote, com a mesma chave usada no envio com sinal', async () => {
    const [tipo, job] = await mover(['101', '102']);
    expect(tipo).toBe('mover_pasto_lote');
    expect(job.payload).toMatchObject({ loteId: 'l1', pastoDestino: 'pb' });
    const [nome, params] = rpc.mock.calls[0];
    expect(nome).toBe('mover_lote_de_pasto_idem');
    expect(params.p_chave).toBe(job.chave);
    expect(job.payload.chave).toBe(job.chave);
  });

  it('só parte do lote continua guardada animal por animal', async () => {
    const [tipo, job] = await mover(['101']);
    expect(tipo).toBe('mover_pasto_animais');
    expect(job.payload).toMatchObject({ animalIds: ['a1'], pastoOrigem: 'pa', pastoDestino: 'pb' });
    expect(rpc.mock.calls[0][0]).toBe('mover_animais_de_pasto');
  });
});
