import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { renderHook, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({
  pedidos: [] as string[],
  juntas: 0,
  pico: 0,
  falhar: '' as string,
  respostas: {} as Record<string, unknown>,
  especies: ['bovino'],
  cabecas: {} as Record<string, number>,
  enviados: {} as Record<string, any>,
}));

vi.mock('../../../lib/supabase', () => {
  const responder = (nome: string, vazio: unknown) => async () => {
    m.pedidos.push(nome);
    m.juntas += 1;
    m.pico = Math.max(m.pico, m.juntas);
    await new Promise((r) => {
      setTimeout(r, 5);
    });
    m.juntas -= 1;
    return m.falhar === nome
      ? { data: null, error: { message: 'caiu', code: 'X' }, count: null }
      : { data: m.respostas[nome] ?? vazio, error: null, count: 0 };
  };
  const cadeia = (nome: string) => {
    let especie = '';
    const ir = async () => {
      const r = await responder(nome, [])();
      return { ...r, count: m.cabecas[especie] ?? r.count };
    };
    const q: any = new Proxy(
      {},
      {
        get: (_, k) =>
          k === 'then'
            ? (ok: any, erro: any) => ir().then(ok, erro)
            : k === 'maybeSingle' || k === 'single'
              ? responder(nome, null)
              : (coluna: string, valor: string) => {
                  especie = coluna === 'especie_id' ? valor : especie;
                  return q;
                },
      }
    );
    return q;
  };
  return {
    supabase: {
      from: cadeia,
      rpc: (nome: string, args: any) => {
        m.enviados[nome] = args;
        return { then: (ok: any, erro: any) => responder(nome, {})().then(ok, erro) };
      },
    },
  };
});
vi.mock('../../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    isGlobalMode: false,
    activeFarmId: 'f1',
    activeTenantId: 't1',
    farms: [{ id: 'f1' }],
    especieId: m.especies.length > 1 ? 'bovino' : null,
    especies: m.especies,
    applyFarmFilter: (q: unknown) => q,
    applyTenantFilter: (q: unknown) => q,
  }),
}));
vi.mock('../../../contexts/TenantContext', () => ({
  useTenant: () => ({ userProfile: { role: 'admin' } }),
}));
vi.mock('../../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: () => true }),
}));

import { useExecutiveData, type FonteHome } from './useExecutiveData';
import { KPI_CATALOGO, KPI_PADRAO } from '../kpiCatalog';

const fontesDe = (ids: string[]) =>
  new Set(KPI_CATALOGO.filter((k) => ids.includes(k.id)).flatMap((k) => k.fontes));

const abrir = async (ids: string[]) => {
  const cliente = new QueryClient();
  const r = renderHook(({ fontes }: { fontes: Set<FonteHome> }) => useExecutiveData(fontes), {
    initialProps: { fontes: fontesDe(ids) },
    wrapper: ({ children }: { children: React.ReactNode }) => (
      <QueryClientProvider client={cliente}>{children}</QueryClientProvider>
    ),
  });
  await waitFor(() => expect(r.result.current.atualizando).toBe(false), { timeout: 5_000 });
  return r;
};

/** Contas que só servem a um indicador que não é do padrão. */
const SO_SOB_ESCOLHA: Record<string, string[]> = {
  get_dashboard_custeio: ['arroba_custo'],
  reproducao_painel: ['prenhez'],
  get_paddock_lotation_summary: ['lotacao'],
  abastecimentos: ['diesel'],
  fn_preco_boi_praca: ['arroba_custo', 'valor_rebanho'],
  vw_mercado_cotacoes: ['arroba_custo', 'valor_rebanho', 'preco_arroba'],
  animais: ['mortalidade'],
};

describe('dados do painel de entrada', () => {
  beforeEach(() => {
    m.pedidos = [];
    m.juntas = 0;
    m.pico = 0;
    m.falhar = '';
    m.respostas = {};
    m.especies = ['bovino'];
    m.cabecas = {};
    m.enviados = {};
  });

  it('só gado: nenhuma pergunta a mais e nenhuma espécie enviada', async () => {
    const { result } = await abrir(KPI_PADRAO);
    expect(result.current.criacaoPrincipal).toBeNull();
    expect(m.enviados.get_dashboard_resumo).not.toHaveProperty('p_especie');
    expect(m.enviados.get_painel_executivo).not.toHaveProperty('p_especie');
  });

  it('com mais de uma criação, os números são os da que tem mais animais', async () => {
    m.especies = ['bovino', 'ovino'];
    m.cabecas = { bovino: 10, ovino: 200 };
    const { result } = await abrir(KPI_PADRAO);
    await waitFor(() => expect(result.current.criacaoPrincipal).toBe('ovino'));
    await waitFor(() => expect(m.enviados.get_painel_executivo?.p_especie).toBe('ovino'));
    expect(m.enviados.get_dashboard_resumo.p_especie).toBe('ovino');
    expect(m.enviados.get_dashboard_gmd.p_especie).toBe('ovino');
    expect(result.current.data.resumo).not.toBeUndefined();
  });

  it('no padrão, não faz conta de indicador que não está na tela', async () => {
    const { result } = await abrir(KPI_PADRAO);
    expect(Object.keys(SO_SOB_ESCOLHA).filter((n) => m.pedidos.includes(n))).toEqual([]);
    // e continua lendo o que os blocos da tela mostram
    for (const nome of [
      'get_dashboard_resumo',
      'get_dashboard_gmd',
      'get_painel_executivo',
      'financeiro_dre',
      'contas_bancarias',
      'contas_pagar',
      'contas_receber',
      'get_inventory_dashboard_stats',
      'sanidade',
      'pesagens',
      'eventos_reprodutivos',
      'lotes',
    ]) {
      expect(m.pedidos, nome).toContain(nome);
    }
    expect(result.current.comErro).toBe(false);
    expect(result.current.carregandoFonte.size).toBe(0);
  });

  it.each(KPI_CATALOGO.map((k) => k.id))(
    'indicador escolhido "%s" busca o que precisa',
    async (id) => {
      const { result } = await abrir([id]);
      for (const [nome, quem] of Object.entries(SO_SOB_ESCOLHA)) {
        expect(m.pedidos.includes(nome), nome).toBe(quem.includes(id));
      }
      expect(result.current.falhou.size).toBe(0);
    }
  );

  it('trocar o indicador na tela aberta carrega o novo', async () => {
    const { rerender, result } = await abrir(KPI_PADRAO);
    rerender({ fontes: fontesDe(['caixa', 'ebitda', 'rebanho', 'arroba_custo']) });
    expect(result.current.atualizando).toBe(true);
    await waitFor(() => expect(m.pedidos).toContain('get_dashboard_custeio'));
  });

  it('não dispara tudo de uma vez', async () => {
    await abrir(KPI_PADRAO);
    // três consultas por vez; a maior delas (caixa) lê quatro tabelas juntas
    expect(m.pico).toBeLessThanOrEqual(6);
  });

  it('se só o resultado do mês falhar, o caixa continua', async () => {
    m.falhar = 'financeiro_dre';
    const { result } = await abrir(KPI_PADRAO);
    expect([...result.current.falhou]).toEqual(['dre']);
    expect(result.current.comErro).toBe(true);
    expect(result.current.data.caixa).not.toBeNull();
  }, 10_000);
});
