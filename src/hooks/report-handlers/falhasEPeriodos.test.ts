/**
 * Roda todos os relatórios do catálogo com o banco simulado. Três travas do Lote 11:
 * consulta que falha nunca some calada, período usado sem escolha aparece no papel, lista longa vem inteira.
 */
import { beforeEach, describe, expect, it, vi } from 'vitest';

interface Chamada {
  alvo: string;
  metodos: [string, ...any[]][];
}
const m = vi.hoisted(() => ({
  chamadas: [] as { alvo: string; metodos: any[] }[],
  falhaEm: -1,
  linhas: {} as Record<string, any>,
}));
vi.mock('../../lib/supabase', () => {
  const consulta = (alvo: string, ...args: any[]) => {
    const n = m.chamadas.length;
    const c = { alvo, metodos: [['args', ...args]] as any[] };
    m.chamadas.push(c);
    const q: any = new Proxy(
      {},
      {
        get: (_a, metodo: string) => {
          if (metodo === 'then') {
            const todas = m.linhas[alvo] ?? [];
            const faixa = c.metodos.filter((x) => x[0] === 'range').at(-1);
            const data = !Array.isArray(todas)
              ? todas
              : faixa
                ? todas.slice(faixa[1], faixa[2] + 1)
                : todas.slice(0, 1000);
            const um = c.metodos.some((x) => /single/i.test(x[0]));
            const r =
              n === m.falhaEm
                ? { data: null, count: null, error: { message: 'caiu', code: 'XX000' } }
                : { data: um ? null : data, count: todas.length, error: null };
            return (ok: any, nao: any) => Promise.resolve(r).then(ok, nao);
          }
          return (...a: any[]) => {
            c.metodos.push([metodo, ...a]);
            return q;
          };
        },
      }
    );
    return q;
  };
  return {
    supabase: {
      from: (t: string) => consulta(t),
      rpc: (f: string, a: any) => consulta(`rpc:${f}`, a),
      auth: { getUser: async () => ({ data: { user: null } }) },
    },
  };
});

import { CATALOGO_RELATORIOS, RELATORIOS_COM_PERIODO } from '../../pages/Reports/catalogo';
import { handlers } from '.';

const T = 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
const rodar = async (id: string, falhaEm = -1, filtros = {}) => {
  m.chamadas = [];
  m.falhaEm = falhaEm;
  try {
    const r = await handlers[id](T, undefined, 1, 10000, filtros);
    return { ...r, chamadas: m.chamadas as Chamada[] };
  } catch (e) {
    return { error: String((e as Error).message ?? e), chamadas: m.chamadas as Chamada[] } as any;
  }
};
const ids = CATALOGO_RELATORIOS.map((r) => r.id);

/** Enfeite do relatório: a falta dele não muda nenhum número nem linha. */
const SEM_EFEITO = new Set<string>([]);

describe('todos os relatórios com o banco simulado', () => {
  beforeEach(() => {
    m.linhas = {
      'rpc:rebanho_evolucao': { totais: { saldo_final: 0 } },
      'rpc:haras_registros': { pendencias: [], enviados: [], regras: [] },
    };
    vi.spyOn(console, 'error').mockImplementation(() => {});
    vi.spyOn(console, 'warn').mockImplementation(() => {});
  });

  it.each(ids)('%s: qualquer consulta que falhe vira erro ou aviso', async (id) => {
    const certo = await rodar(id);
    expect(certo.error ?? null, `${id} sem falha`).toBeNull();
    const caladas: string[] = [];
    for (let n = 0; n < certo.chamadas.length; n++) {
      const r = await rodar(id, n);
      const { alvo } = certo.chamadas[n];
      const avisou = JSON.stringify(r.meta?.avisos) !== JSON.stringify(certo.meta?.avisos);
      if (!r.error && !avisou && !SEM_EFEITO.has(`${id} ${alvo}`)) {
        caladas.push(alvo);
      }
    }
    expect(caladas).toEqual([]);
  });

  it.each([...RELATORIOS_COM_PERIODO])(
    '%s: período usado sem escolha da pessoa sai escrito',
    async (id) => {
      const r = await rodar(id);
      const datas = r.chamadas.flatMap((c: Chamada) =>
        c.metodos.flatMap(([metodo, ...a]) =>
          metodo === 'args' ? [a[0]?.p_inicio, a[0]?.p_ini] : metodo === 'gte' ? [a[1]] : []
        )
      );
      const usou = datas.filter(
        (d: unknown) => /^\d{4}-/.test(String(d)) && !/^1900/.test(String(d))
      );
      if (usou.length > 0) {
        expect(r.meta?.periodo, `consultou a partir de ${usou[0]}`).toBeTruthy();
      }
    }
  );

  it.each([
    ['inadimplencia', 'rpc:relatorio_inadimplencia'],
    ['extrato-por-conta', 'rpc:relatorio_extrato_conta'],
    ['31', 'rpc:financeiro_dre'],
  ])('%s: passa de mil linhas sem cortar', async (id, alvo) => {
    m.linhas[alvo] = Array.from({ length: 2300 }, (_, i) => ({
      r_cliente: `c${i}`,
      r_total: 1,
      grupo: 'DESPESA',
      linha: `Conta ${i}`,
      mes: '2026-12-01',
      valor: -1,
      qtd: 1,
    }));
    const r = await rodar(id, -1, { dateStart: '2026-01-01', dateEnd: '2026-12-31' });
    expect(r.totalCount).toBeGreaterThanOrEqual(2300);
  });

  it('Pastos: a linha leva número puro, porque a tela calcula e edita com ela', async () => {
    m.linhas.pastos = [
      { id: 'p', nome: 'Pasto', area: 10, animais: [{ peso_atual: 450, status: 'ATIVO' }] },
    ];
    const r = await handlers.pastagens(T, undefined, 1, 500);
    expect(r.data[0]).toMatchObject({ area: 10, lotacao: 1 });
    const area = r.columns.find((c: any) => c.header === 'Área') as any;
    expect(area.accessor(r.data[0])).toBe('10,00 ha');
  });

  it('inventário do rebanho: o total é o do filtro, não o do rebanho inteiro', async () => {
    m.linhas.animais = [{ id: 'a' }, { id: 'b' }];
    m.linhas.vw_animais_metricas_dashboard = [{ id: 'a' }, { id: 'b' }];
    m.linhas['rpc:get_animal_stats'] = { total_live: 16 };
    const r = await rodar('3', -1, { searchTerm: 'zz' });
    expect(r.totalCount).toBe(r.meta.filteredCount);
    expect(r.totalCount).not.toBe(16);
  });

  it('fluxo de caixa: fôlego não muda com o período e os cartões somam o período do relatório', async () => {
    m.linhas['rpc:financeiro_fluxo_caixa'] = [
      { type: 'inflow', status: 'paid', amount: 100 },
      { type: 'outflow', status: 'paid', amount: 30 },
      { type: 'outflow', status: 'pending', amount: 50 },
    ];
    m.linhas['rpc:calculate_cash_flow_summary'] = { inMonth: 7, outMonth: 25 };
    m.linhas['rpc:get_banking_consolidated_balance'] = { total_balance: 1000 };
    const a = await rodar('6', -1, { dateStart: '2025-01-01', dateEnd: '2025-01-31' });
    const valor = (r: any, id: string) => r.stats.find((s: any) => s.id === id);
    expect(valor(a, 'resultado')).toMatchObject({ label: 'Resultado do período (caixa)' });
    expect(valor(a, 'resultado').value).toContain('70,00');
    expect(valor(a, 'resultado').change).toMatch(/Entrou.*100,00.*saiu.*30,00/);
    expect(valor(a, 'runway').value).toBe('38,0 meses');
    const fluxos = a.chamadas.filter((c: Chamada) => c.alvo === 'rpc:financeiro_fluxo_caixa');
    expect(fluxos.some((c: Chamada) => c.metodos[0][1].p_inicio > '2026')).toBe(true);
    const tela = await rodar('fluxo-caixa', -1, { inicio: '2025-01-01', fim: '2025-01-31' });
    expect(valor(tela, 'resultado')).toMatchObject({ label: 'Resultado do mês (caixa)' });
    expect(valor(tela, 'resultado').change).toMatch(/Entrou.*7,00.*saiu.*25,00/);
  });

  it('resultado por lote vendido avisa quando não há custo lançado', async () => {
    m.linhas['rpc:relatorio_resultado_lote_vendido'] = [
      { r_lote: 'ENGORDA', r_receita: 100, r_custo_vendidos: 0, r_margem: 100 },
    ];
    expect((await rodar('resultado-lote-vendido')).meta.avisos[0]).toContain('ENGORDA');
  });
});
