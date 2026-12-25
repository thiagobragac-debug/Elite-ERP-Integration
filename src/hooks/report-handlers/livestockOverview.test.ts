import { beforeEach, describe, expect, it, vi } from 'vitest';

/*
 * Painel do rebanho: cada informação é pedida uma vez. Antes o painel consultava resumo, lotação, fila de manejo e
 * pesagens, esperava a mais lenta e pedia as quatro de novo; o ganho de peso era calculado por duas contas.
 */
const rpcChamadas: string[] = [];
const tabelasConsultadas: string[] = [];
let respostas: Record<string, { data: unknown; error: { message: string } | null }> = {};
let linhas: Record<string, unknown[]> = {};
let tabelasForaDoAr = false;

vi.mock('../../lib/supabase', () => {
  const builder = (tabela: string) => {
    tabelasConsultadas.push(tabela);
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const q: any = new Proxy(
      {},
      {
        get: (_t, p: string) => {
          if (p === 'then') {
            return (res: (v: unknown) => void) =>
              res(
                tabelasForaDoAr
                  ? { data: null, error: { message: 'sem resposta' }, count: null }
                  : { data: linhas[tabela] ?? [], error: null, count: 0 }
              );
          }
          if (p === 'maybeSingle') {
            return () => Promise.resolve({ data: null, error: null });
          }
          return () => q;
        },
      }
    );
    return q;
  };
  return {
    supabase: {
      from: (t: string) => builder(t),
      rpc: (nome: string) => {
        rpcChamadas.push(nome);
        return Promise.resolve(respostas[nome] ?? { data: null, error: null });
      },
    },
  };
});

import { livestockOverview } from './livestockOverview';

const vezes = (lista: string[], nome: string) => lista.filter((n) => n === nome).length;
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const cartao = (r: any, rotulo: string) => r.stats.find((s: any) => s.label === rotulo);

describe('painel do rebanho', () => {
  beforeEach(() => {
    rpcChamadas.length = 0;
    tabelasConsultadas.length = 0;
    linhas = {};
    tabelasForaDoAr = false;
    respostas = {
      get_dashboard_resumo: {
        data: { cabecas: 507, ativos: 500, quarentena: 7, carencia_animais: 139 },
        error: null,
      },
      get_paddock_lotation_summary: {
        data: { ua_total: 330, capacidade_total: 500, media_lotacao: 0.66, pastos_total: 4 },
        error: null,
      },
      get_dashboard_gmd: { data: { gmd: 0.842, animais: 40, intervalos: 40 }, error: null },
      reproducao_painel: { data: { total_prenhas: 12, vazias: 3 }, error: null },
    };
  });

  it('pede cada informação uma vez e não usa a conta antiga de ganho de peso', async () => {
    const r = await livestockOverview('t1', 'f1');

    for (const nome of [
      'get_dashboard_resumo',
      'get_paddock_lotation_summary',
      'get_dashboard_gmd',
      'reproducao_painel',
    ]) {
      expect(vezes(rpcChamadas, nome), nome).toBe(1);
    }
    expect(vezes(rpcChamadas, 'calculate_herd_gmd')).toBe(0);
    // fila de manejo + dia do último manejo; última pesagem; parâmetros da fazenda
    expect(vezes(tabelasConsultadas, 'sanidade')).toBe(2);
    expect(vezes(tabelasConsultadas, 'pesagens')).toBe(1);
    expect(vezes(tabelasConsultadas, 'fazendas')).toBe(1);

    expect(cartao(r, 'Rebanho (cabeças)').value).toBe('507 Cabeças');
    expect(cartao(r, 'Rebanho (cabeças)').change).toBe('7 em quarentena');
    expect(cartao(r, 'GMD Médio (Rebanho)').value).toBe('0,842 kg/dia');
    expect(cartao(r, 'Taxa de Lotação').value).toBe('0,66 UA/ha');
    expect(cartao(r, 'Animais em Carência').value).toBe('139');
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    expect((r as any).meta.prenhez).toMatchObject({
      prenhas: 12,
      diagnosticadas: 15,
      texto: '80,0%',
    });
  });

  it('sem pesagem válida em 30 dias, mostra a data da última e segue sem a conta antiga', async () => {
    respostas.get_dashboard_gmd = { data: { gmd: null, animais: 0, intervalos: 0 }, error: null };
    linhas.pesagens = [{ data_pesagem: '2026-09-10' }];

    const r = await livestockOverview('t1', 'f1');

    expect(vezes(rpcChamadas, 'calculate_herd_gmd')).toBe(0);
    expect(cartao(r, 'GMD Médio (Rebanho)').value).toBe('---');
    expect(cartao(r, 'GMD Médio (Rebanho)').subtitle).toContain('última em 10/09/2026');
  });

  it('a conta antiga só entra quando a nova não respondeu', async () => {
    respostas.get_dashboard_gmd = { data: null, error: { message: 'tempo esgotado' } };
    respostas.calculate_herd_gmd = { data: 0.5, error: null };
    vi.spyOn(console, 'warn').mockImplementation(() => {});

    const r = await livestockOverview('t1', 'f1');

    expect(vezes(rpcChamadas, 'calculate_herd_gmd')).toBe(1);
    expect(cartao(r, 'GMD Médio (Rebanho)').value).toBe('0,500 kg/dia');
  });

  it('resumo fora do ar: cai para a contagem direta e o painel segue', async () => {
    respostas.get_dashboard_resumo = { data: null, error: { message: 'sem resposta' } };
    vi.spyOn(console, 'warn').mockImplementation(() => {});

    const r = await livestockOverview('t1', 'f1');

    expect(r.error).toBeUndefined();
    expect(vezes(tabelasConsultadas, 'animais')).toBe(1);
    expect(cartao(r, 'Animais em Carência').value).toBe('---');
    expect(cartao(r, 'Taxa de Lotação').value).toBe('0,66 UA/ha');
  });

  it('nada do rebanho respondeu: avisa a falha em vez de mostrar um painel de traços', async () => {
    const caiu = { data: null, error: { message: 'sem resposta' } };
    respostas = {
      get_dashboard_resumo: caiu,
      get_paddock_lotation_summary: caiu,
      get_dashboard_gmd: caiu,
      reproducao_painel: caiu,
    };
    tabelasForaDoAr = true;
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    vi.spyOn(console, 'error').mockImplementation(() => {});

    const r = await livestockOverview('t1', 'f1');

    expect(r.error).toBeTruthy();
    expect(r.stats).toEqual([]);
  });
});
