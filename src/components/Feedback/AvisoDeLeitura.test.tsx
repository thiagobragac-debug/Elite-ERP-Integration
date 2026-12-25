import { QueryClient, QueryClientProvider, useQuery } from '@tanstack/react-query';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { MemoryRouter } from 'react-router-dom';
import { esquecerLeituras, fetchQueObservaOSinal } from '../../lib/conexao';
import { AvisoDeLeitura } from './AvisoDeLeitura';

function Tela({ chave, ler }: { chave: string; ler: () => Promise<unknown> }) {
  const { data } = useQuery({ queryKey: [chave], queryFn: ler, retry: false });
  return <p>{data ? 'chegou' : 'vazio'}</p>;
}
const abrir = (ler: () => Promise<unknown>, chave = 'lotes') =>
  render(
    <MemoryRouter>
      <QueryClientProvider client={new QueryClient()}>
        <AvisoDeLeitura />
        <Tela chave={chave} ler={ler} />
      </QueryClientProvider>
    </MemoryRouter>
  );

describe('AvisoDeLeitura', () => {
  it('leitura que falha avisa, e tentar de novo limpa o aviso', async () => {
    const ler = vi.fn().mockRejectedValueOnce(new Error('timeout')).mockResolvedValue([1]);
    abrir(ler);
    expect(await screen.findByRole('alert')).toHaveTextContent('não carregou');
    fireEvent.click(screen.getByRole('button', { name: 'Tentar de novo' }));
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull());
    expect(screen.getByText('chegou')).toBeInTheDocument();
  });

  it('relatório que devolve o erro junto do resultado também avisa', async () => {
    abrir(async () => ({ data: [], error: 'Tempo esgotado' }), 'report');
    expect(await screen.findByRole('alert')).toBeInTheDocument();
  });

  it('não avisa quando carregou nem quando é só falta de permissão', async () => {
    abrir(async () => [1]);
    expect(await screen.findByText('chegou')).toBeInTheDocument();
    expect(screen.queryByRole('alert')).toBeNull();
    const negado = vi.fn().mockRejectedValue({ code: '42501', message: 'permission denied' });
    abrir(negado, 'financeiro');
    await waitFor(() => expect(negado).toHaveBeenCalled());
    await Promise.resolve();
    expect(screen.queryByRole('alert')).toBeNull();
  });

  it('tela que ignora o erro da leitura também avisa, e a leitura que volta limpa', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const url = 'https://x.supabase.co/rest/v1/profiles_view?select=*&created_at=gte.1';
    const rede = vi
      .spyOn(globalThis, 'fetch')
      .mockResolvedValue(new Response('{}', { status: 500 }));
    abrir(async () => [1]);
    await fetchQueObservaOSinal(url);
    expect(screen.queryByRole('alert')).toBeNull();
    await act(() => vi.advanceTimersByTimeAsync(3_100));
    expect(screen.getByRole('alert')).toBeInTheDocument();
    rede.mockResolvedValue(new Response('[]', { status: 200 }));
    await act(async () => void (await fetchQueObservaOSinal(url.replace('gte.1', 'gte.2'))));
    expect(screen.queryByRole('alert')).toBeNull();
    // falta de permissão é resposta, não falha
    rede.mockResolvedValue(new Response('{}', { status: 403 }));
    await fetchQueObservaOSinal(url);
    await act(() => vi.advanceTimersByTimeAsync(3_100));
    expect(screen.queryByRole('alert')).toBeNull();
    act(() => esquecerLeituras());
    rede.mockRestore();
    vi.useRealTimers();
  });

  it('está na moldura do sistema: vale para todas as telas', () => {
    expect(readFileSync('src/components/Layout/Layout.tsx', 'utf8')).toMatch(
      /<AvisoDeLeitura \/>[\s\S]{0,500}<Outlet \/>/
    );
  });
});
