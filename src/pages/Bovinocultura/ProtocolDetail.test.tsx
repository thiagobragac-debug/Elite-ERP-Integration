import React from 'react';
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

const rpc = vi.fn().mockResolvedValue({ data: null, error: null });
const protocolo = {
  id: 'p1',
  nome: 'ZZ Protocolo',
  tipo: 'IATF',
  status: 'ativo',
  data_inicio: '2026-12-01',
  tecnico_resp: null,
  template: null,
  protocolo_etapas: [
    {
      id: 'e1',
      nome_etapa: 'D0',
      ordem: 1,
      status: 'realizada',
      obrigatorio: true,
      data_prevista: '2026-12-01',
      tipo_acao: 'farmaco',
    },
    {
      id: 'e2',
      nome_etapa: 'D10',
      ordem: 2,
      status: 'pendente',
      obrigatorio: true,
      data_prevista: '2026-12-11',
      tipo_acao: 'ia',
    },
  ],
  protocolo_animais: [
    {
      id: 'pa1',
      animal_id: 'a1',
      status: 'ativo',
      resultado_final: null,
      animais: { id: 'a1', brinco: '101', status: 'ATIVO', deleted_at: null },
    },
  ],
};

vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: (...a: unknown[]) => rpc(...a),
    from: () => {
      const q: any = new Proxy(
        {},
        {
          get: (_t, p) =>
            p === 'single' ? () => Promise.resolve({ data: protocolo, error: null }) : () => q,
        }
      );
      return q;
    },
  },
}));
vi.mock('../../hooks/useFarmFilter', () => ({ useFarmFilter: () => ({ activeTenantId: 't1' }) }));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));
vi.mock('./components/ProtocolStepExecutor', () => ({ ProtocolStepExecutor: () => null }));
vi.mock('../../components/Navigation/Breadcrumb', () => ({ Breadcrumb: () => null }));

import { ProtocolDetail } from './ProtocolDetail';

const montar = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter initialEntries={['/p/p1']}>
        <Routes>
          <Route path="/p/:id" element={<ProtocolDetail />} />
        </Routes>
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('ProtocolDetail (REP-15)', () => {
  beforeEach(() => rpc.mockClear());

  it('desfaz a última etapa realizada pedindo o motivo', async () => {
    vi.spyOn(window, 'prompt').mockReturnValue('data errada');
    montar();
    fireEvent.click(await screen.findByText('Desfazer última etapa'));
    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith('desfazer_etapa_protocolo', {
        p_etapa_id: 'e1',
        p_motivo: 'data errada',
      })
    );
  });

  it('sem motivo não chama o servidor', async () => {
    vi.spyOn(window, 'prompt').mockReturnValue('');
    montar();
    fireEvent.click(await screen.findByText('Desfazer última etapa'));
    expect(rpc).not.toHaveBeenCalled();
  });

  it('retira a matriz da linha com motivo; incluir aparece enquanto nenhuma etapa obrigatória foi realizada', async () => {
    vi.spyOn(window, 'prompt').mockReturnValue('morreu');
    montar();
    fireEvent.click(await screen.findByText('Retirar'));
    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith('protocolo_retirar_matriz', {
        p_protocolo_id: 'p1',
        p_animal_id: 'a1',
        p_motivo: 'morreu',
      })
    );
    // D0 obrigatória já realizada → não oferece incluir matriz
    expect(screen.queryByText('Incluir matriz')).toBeNull();
  });
});
