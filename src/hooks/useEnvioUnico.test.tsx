import { act, renderHook } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { jaGravado, useEnvioUnico } from './useEnvioUnico';

describe('useEnvioUnico', () => {
  it('dois toques seguidos gravam uma vez; depois de terminar, libera', async () => {
    const { result } = renderHook(() => useEnvioUnico());
    let terminar = () => {};
    const gravar = vi.fn(
      () =>
        new Promise<void>((ok) => {
          terminar = ok;
        })
    );
    await act(async () => {
      void result.current.enviar('fixar', gravar);
      void result.current.enviar('fixar', gravar);
      void result.current.enviar('fixar', gravar);
    });
    expect(gravar).toHaveBeenCalledTimes(1);
    expect(result.current.ocupado('fixar')).toBe(true);
    expect(result.current.ocupado('hedge')).toBe(false);
    await act(async () => terminar());
    expect(result.current.ocupado('fixar')).toBe(false);
    await act(async () => {
      void result.current.enviar('fixar', gravar);
    });
    expect(gravar).toHaveBeenCalledTimes(2);
  });

  it('erro na gravação também libera o botão', async () => {
    const { result } = renderHook(() => useEnvioUnico());
    await act(async () => {
      await result.current.enviar('x', () => Promise.reject(new Error('rede'))).catch(() => {});
    });
    expect(result.current.ocupado('x')).toBe(false);
  });

  it('a tentativa repetida leva o mesmo id; depois de concluir, id novo', () => {
    const { result } = renderHook(() => useEnvioUnico());
    const id = result.current.idDoEnvio('fixar');
    expect(result.current.idDoEnvio('fixar')).toBe(id);
    result.current.concluirEnvio('fixar');
    expect(result.current.idDoEnvio('fixar')).not.toBe(id);
  });

  it('só a repetição do próprio id conta como já gravado', () => {
    const m = 'duplicate key value violates unique constraint';
    expect(jaGravado({ code: '23505', message: `${m} "contratos_fixacoes_pkey"` })).toBe(true);
    expect(jaGravado({ code: '23505', message: `${m} "uq_outra"` })).toBe(false);
    expect(jaGravado(null)).toBe(false);
  });
});
