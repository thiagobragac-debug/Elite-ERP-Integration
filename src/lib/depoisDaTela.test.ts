import { act, renderHook } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ emAndamento: 0 }));
vi.mock('../contexts/QueryProvider', () => ({
  queryClient: { isFetching: () => m.emAndamento },
}));
import {
  ESPERA_MAXIMA_MS,
  segurarAvisos,
  soltarQuandoATelaTerminar,
  useDepoisDaTela,
} from './depoisDaTela';

describe('avisos da moldura esperam a tela', () => {
  let cancelar = () => {};
  beforeEach(() => {
    vi.useFakeTimers();
    m.emAndamento = 1;
  });
  afterEach(() => {
    act(() => cancelar());
    vi.useRealTimers();
  });
  const passar = (ms: number) => act(() => void vi.advanceTimersByTime(ms));

  it('fora da moldura ninguém espera', () => {
    expect(renderHook(() => useDepoisDaTela()).result.current).toBe(true);
  });

  it('já nascem esperando e só saem quando a tela para de consultar', () => {
    segurarAvisos();
    const { result } = renderHook(() => useDepoisDaTela());
    expect(result.current).toBe(false);
    cancelar = soltarQuandoATelaTerminar();
    passar(2000);
    expect(result.current).toBe(false);
    m.emAndamento = 0;
    passar(1000);
    expect(result.current).toBe(true);
  });

  it('com internet ruim, saem no prazo máximo mesmo com a tela ainda consultando', () => {
    segurarAvisos();
    const { result } = renderHook(() => useDepoisDaTela());
    cancelar = soltarQuandoATelaTerminar();
    passar(ESPERA_MAXIMA_MS + 200);
    expect(result.current).toBe(true);
  });

  it('sair da moldura solta quem ainda esperava', () => {
    segurarAvisos();
    const { result } = renderHook(() => useDepoisDaTela());
    cancelar = soltarQuandoATelaTerminar();
    act(() => cancelar());
    expect(result.current).toBe(true);
  });
});
