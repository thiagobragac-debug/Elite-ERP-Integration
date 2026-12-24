import { readFileSync } from 'node:fs';
import { act, renderHook } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { criarFilaOffline } from '../utils/filaOffline';

const confirmar = vi.fn();
vi.mock('../../../lib/dialogos', () => ({ confirmar: (...a: unknown[]) => confirmar(...a) }));
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: async () => ({ data: { session: { user: {} } } }),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe: vi.fn() } } }),
    },
  },
}));

import { useFilaPendencias } from './useFilaPendencias';

type Reg = { id: string; x: number };
const fila = criarFilaOffline<Reg>('teste_salvar_fila');
const abrir = (enviar: (r: Reg) => Promise<void>) =>
  renderHook(() =>
    useFilaPendencias<Reg>({ fila, tenantId: 't', enviar, aoEntregar: vi.fn(), rotulo: 'x' })
  ).result;
const erro = (code: string, message: string) => Object.assign(new Error(message), { code });

describe('salvar: guarda no aparelho antes de enviar', () => {
  beforeEach(() => {
    localStorage.clear();
    confirmar.mockReset();
  });

  it('durante o envio o registro já está no aparelho; confirmado, sai de lá', async () => {
    let noAparelho = 0;
    const r = abrir(async () => {
      noAparelho = fila.ler('t').length;
    });
    await act(async () => {
      expect(await r.current.salvar({ id: 'a', x: 1 })).toBe('enviado');
    });
    expect(noAparelho).toBe(1);
    expect(fila.ler('t')).toHaveLength(0);
  });

  it('a rede cai no meio: fica guardado, uma vez só', async () => {
    const r = abrir(async () => {
      throw new TypeError('Failed to fetch');
    });
    await act(async () => {
      expect(await r.current.salvar({ id: 'a', x: 1 })).toBe('guardado');
      expect(await r.current.salvar({ id: 'a', x: 1 })).toBe('guardado');
    });
    expect(fila.ler('t')).toHaveLength(1);
  });

  it('o servidor já tinha recebido: conta como entregue', async () => {
    const r = abrir(async () => {
      throw erro('23505', 'duplicate key');
    });
    await act(async () => {
      expect(await r.current.salvar({ id: 'a', x: 1 })).toBe('enviado');
    });
    expect(fila.ler('t')).toHaveLength(0);
  });

  it('recusa de lançamento novo volta para o formulário e não fica na fila', async () => {
    const r = abrir(async () => {
      throw erro('22023', 'A data está no futuro.');
    });
    await act(async () => {
      await expect(r.current.salvar({ id: 'a', x: 1 })).rejects.toThrow('A data está no futuro.');
    });
    expect(confirmar).not.toHaveBeenCalled();
    expect(fila.ler('t')).toHaveLength(0);
  });

  it('recusa de quem já estava nas pendências mantém o registro com o motivo', async () => {
    fila.enfileirar('t', { id: 'a', x: 1 });
    const r = abrir(async () => {
      throw erro('22023', 'A data está no futuro.');
    });
    await act(async () => {
      await expect(r.current.salvar({ id: 'a', x: 2 })).rejects.toThrow();
    });
    expect(fila.ler('t')).toMatchObject([{ registro: { x: 2 }, situacao: 'RECUSADO' }]);
  });

  it('tanque sem saldo: oferece guardar para reenviar depois que o escritório resolver', async () => {
    confirmar.mockResolvedValue(true);
    const r = abrir(async () => {
      throw erro('P0001', 'Saldo insuficiente no tanque.');
    });
    await act(async () => {
      expect(await r.current.salvar({ id: 'a', x: 1 })).toBe('aguardando');
    });
    expect(fila.ler('t')).toMatchObject([{ situacao: 'RECUSADO' }]);
  });

  it('aparelho sem espaço: envia direto; sem sinal, avisa que não guardou', async () => {
    const cheio = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError');
    });
    let comSinal = true;
    const r = abrir(async () => {
      if (!comSinal) {
        throw new TypeError('Failed to fetch');
      }
    });
    await act(async () => {
      expect(await r.current.salvar({ id: 'a', x: 1 })).toBe('enviado');
      comSinal = false;
      await expect(r.current.salvar({ id: 'b', x: 1 })).rejects.toThrow(/NÃO foi guardado/);
    });
    cheio.mockRestore();
  });

  it('resposta que nunca vem não prende a tela: guarda depois de 15 segundos', async () => {
    vi.useFakeTimers();
    const r = abrir(() => new Promise(() => {}));
    let saida: string | undefined;
    await act(async () => {
      void r.current.salvar({ id: 'a', x: 1 }).then((v) => {
        saida = v;
      });
      await vi.advanceTimersByTimeAsync(16_000);
    });
    vi.useRealTimers();
    expect(saida).toBe('guardado');
    expect(fila.ler('t')).toHaveLength(1);
  });
});

describe('trava: toda fila da Frota sobe sozinha e ninguém envia por fora', () => {
  const ler = (f: string) => readFileSync(`src/${f}`, 'utf8');

  it('cada fila de filasFrota.ts está no envio automático', () => {
    const filas = [
      ...ler('pages/Fleet/utils/filasFrota.ts').matchAll(/export const (fila\w+) = criarFila/g),
    ].map((m) => m[1]);
    expect(filas.length).toBeGreaterThanOrEqual(4);
    const automatico = ler('components/OfflineSync/useFilasDaFrota.ts');
    expect(filas.filter((f) => !automatico.includes(`fila: ${f}`))).toEqual([]);
  });

  it('as telas salvam pela fila, nunca chamando o envio direto', () => {
    const telas = [
      'pages/Fleet/CampoFrota.tsx',
      'pages/Fleet/FuelManagement.tsx',
      'pages/Fleet/components/DefeitoCampo.tsx',
      'pages/Fleet/hooks/useUsageLog.ts',
      'pages/Fleet/hooks/useFleetControls.ts',
    ];
    const direto = telas.filter((t) =>
      /\benviar(Abastecimento|Apontamento|Checklist|Defeito)\(|rpc\(\s*'registrar_abastecimento/.test(
        ler(t)
      )
    );
    expect(direto).toEqual([]);
  });
});
