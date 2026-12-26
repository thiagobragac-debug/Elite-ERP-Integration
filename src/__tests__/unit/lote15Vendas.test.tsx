import React from 'react';
import { readdirSync, readFileSync } from 'node:fs';
import { act, render, renderHook, screen } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { describe, expect, it, vi } from 'vitest';

/** Lote 15 (vendas, mercado, embarques e compra de gado): o que a tela oferece tem de valer. */
const permissoes = vi.hoisted(() => ({ negadas: [] as string[] }));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: (m: string) => !permissoes.negadas.includes(m) }),
}));
vi.mock('../../contexts/TenantContext', () => ({ useTenant: () => ({ activeTenantId: 't1' }) }));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: 'f1', canCreate: true }),
}));
vi.mock('../../lib/supabase', () => {
  const base = {
    contratos: 1,
    arrobas_total: 330,
    lado: 'VENDIDO',
    preco_entrada: 300,
    data_entrada: '2026-12-01',
    vencimento: '2027-01-31',
    margem_depositada: 0,
    ajuste_total: 3300,
    ajustes_qtd: 1,
    resultado_liquido: 3300,
  };
  const linhas: Record<string, unknown[]> = {
    vw_hedge_posicoes: [
      { ...base, id: 'p1', ticker: 'BGIF27', status: 'ENCERRADA', preco_saida: 290 },
    ],
    hedge_ajustes: [{ id: 'a1', data: '2026-12-10', valor: 3300 }],
  };
  const de = (tabela: string) => {
    const q: any = new Proxy(
      {},
      {
        get: (_t, p) =>
          p === 'then'
            ? (ok: (v: unknown) => void) => ok({ data: linhas[tabela] ?? [], error: null })
            : () => q,
      }
    );
    return q;
  };
  return { supabase: { from: de, rpc: vi.fn() } };
});

import { HedgePosicoes } from '../../pages/Market/components/HedgePosicoes';
import { useFilters } from '../../pages/Sales/SalesOrders/useFilters';
import { contaDaNegociacao } from '../../utils/negociacaoGado';
import { valorDoRomaneio } from '../../utils/romaneio';

const ler = (a: string) => readFileSync(a, 'utf8').replace(/\r\n/g, '\n');
const MIGRACOES = 'supabase/migrations';
/** A definição que vale: a da última migration que cria a função. */
function definicaoAtual(funcao: string): string {
  const abre = new RegExp(`CREATE (?:OR REPLACE )?FUNCTION (?:public\\.)?${funcao}\\(`, 'i');
  const arquivo = readdirSync(MIGRACOES)
    .filter((f) => f.endsWith('.sql'))
    .sort()
    .reverse()
    .find((f) => abre.test(ler(`${MIGRACOES}/${f}`)));
  const sql = ler(`${MIGRACOES}/${arquivo}`);
  const resto = sql.slice(sql.search(abre));
  const marca = /AS (\$\w*\$)/.exec(resto)![1];
  return resto.slice(0, resto.indexOf(marca, resto.indexOf(marca) + marca.length));
}

describe('G6: o que o pedido envia é gravado', () => {
  const tela = ler('src/pages/Sales/SalesOrders/useSalesMutations.ts');
  const payload = tela.slice(
    tela.indexOf('const payload = {'),
    tela.indexOf('};', tela.indexOf('const payload = {'))
  );
  const campos = [...payload.matchAll(/^ {8}(\w+)[:,]/gm)].map((m) => m[1]);

  it.each(['criar_pedido_venda', 'atualizar_pedido_venda'])('%s grava todos os campos', (fn) => {
    expect(campos).toContain('comissao_base');
    const sql = definicaoAtual(fn);
    expect(campos.filter((c) => !new RegExp(`\\b${c}\\b`).test(sql))).toEqual([]);
  });
});

describe('G7: ajuste do encerramento do hedge', () => {
  const abrir = () =>
    render(
      <QueryClientProvider client={new QueryClient()}>
        <HedgePosicoes rascunho={null} onRegistrada={vi.fn()} />
      </QueryClientProvider>
    );

  it('posição encerrada continua com o botão que leva o ajuste ao Financeiro', async () => {
    permissoes.negadas = [];
    abrir();
    expect(await screen.findByText(/Lançar no Financeiro: 1 ajuste/)).toBeInTheDocument();
    expect(screen.queryByText('Lançar ajuste')).toBeNull();
  });

  it('sem escrita no Financeiro o botão não aparece', async () => {
    permissoes.negadas = ['financeiro'];
    abrir();
    expect(await screen.findByText(/Encerrada a R\$/)).toBeInTheDocument();
    expect(screen.queryByText(/Lançar no Financeiro/)).toBeNull();
  });
});

describe('G9: excluir compra não apaga nota por conta própria', () => {
  it('a exclusão da nota fica só em fn_compra_desfazer_efeitos, que confere de quem ela é', () => {
    expect(definicaoAtual('rpc_excluir_compra_animais')).not.toMatch(
      /DELETE FROM \S*notas_entrada/
    );
    expect(definicaoAtual('fn_compra_desfazer_efeitos')).toMatch(/nota_entrada_propria/);
  });
});

describe('G10: contrato sem valor não escapa da aprovação', () => {
  it('a regra olha o volume vezes o preço e trata o valor zero', () => {
    const sql = definicaoAtual('trg_contratos_aprovacao');
    expect(sql).toMatch(/NEW\.quantidade, 0\) \* COALESCE\(NEW\.preco_unitario/);
    expect(sql).toMatch(/v_valor <= 0 OR/);
  });
});

describe('filtros e resumos', () => {
  it('situação do pedido e aba andam juntas', () => {
    const { result } = renderHook(() => useFilters(), {
      wrapper: ({ children }) => <MemoryRouter>{children}</MemoryRouter>,
    });
    const filtrar = (status: string) =>
      act(() => result.current.setFilterValues({ status, dateStart: '', dateEnd: '' } as any));
    filtrar('delivered');
    expect(result.current.activeTab).toBe('CLOSED');
    filtrar('canceled');
    expect(result.current.activeTab).toBe('OPEN');
    act(() => result.current.handleTabChange('CLOSED'));
    expect(result.current.activeTab).toBe('CLOSED');
    expect(result.current.filterValues.status).toBe('all');
  });

  it('embarque mostra a conta na unidade combinada', () => {
    const base = { arrobas: 150, pesoKg: 4500, cabecas: 10 };
    expect(contaDaNegociacao('ARROBA', 300, base)).toBe('150,0 @ × R$ 300,00');
    expect(contaDaNegociacao('KG', 11.5, base)).toBe('4.500 kg × R$ 11,50');
    expect(contaDaNegociacao('CABECA', 5000, base)).toBe('10 cabeças × R$ 5.000,00');
    expect(contaDaNegociacao('TOTAL', 50000, base)).toBe('Valor fechado do lote');
  });

  it('filtro de valor do embarque usa o acertado depois do acerto', () => {
    const r = { valor_estimado: 5000, valor_liquido: 6500 };
    expect(valorDoRomaneio({ ...r, acerto_data: null } as any)).toBe(5000);
    expect(valorDoRomaneio({ ...r, acerto_data: '2026-12-20' } as any)).toBe(6500);
    const tela = ler('src/pages/Bovinocultura/RomaneioManagement.tsx');
    expect(tela).not.toMatch(/valor_estimado [<>]=/);
  });

  it('cancelar compra de gado pede a mesma permissão que o servidor', () => {
    expect(definicaoAtual('rpc_cancelar_compra_animais')).toMatch(
      /'bovinocultura_compras', 'delete'/
    );
    expect(ler('src/pages/Bovinocultura/PurchaseManagement/index.tsx')).toMatch(
      /can\('bovinocultura_compras', 'delete'\) && aberto/
    );
  });
});
