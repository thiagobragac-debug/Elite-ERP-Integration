import { describe, it, expect, vi, beforeEach } from 'vitest';

// REP-19: a Reprodução pede os números à RPC reproducao_painel e só baixa a PÁGINA de eventos.
let rpcResposta: { data: unknown; error: { message: string } | null } = { data: null, error: null };
const tabelasConsultadas: string[] = [];
const rpcChamadas: Array<{ nome: string; args: Record<string, unknown> }> = [];

const linhasDaPagina = [
  {
    id: 'e1',
    animal_id: 'a1',
    tipo_evento: 'Palpação',
    resultado: 'Prenha',
    data_evento: '2026-10-01',
    animais: { brinco: '101' },
  },
  {
    id: 'e2',
    animal_id: 'a2',
    tipo_evento: 'Monta',
    resultado: 'Realizada',
    data_evento: '2026-09-01',
    animais: { brinco: '102' },
  },
];

vi.mock('../../lib/supabase', () => {
  const builder = (tabela: string) => {
    tabelasConsultadas.push(tabela);
    const q: any = new Proxy(
      {},
      {
        get: (_t, p: string) => {
          if (p === 'then') {
            return (res: (v: unknown) => void) =>
              res({
                data: tabela === 'eventos_reprodutivos' ? linhasDaPagina : [],
                error: null,
                count: 57,
              });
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
      rpc: (nome: string, args: Record<string, unknown>) => {
        rpcChamadas.push({ nome, args });
        return Promise.resolve(rpcResposta);
      },
    },
  };
});

import { reproducao } from './bovinocultura';

const painel = {
  total_eventos: 20000,
  ultimo_evento: '2026-12-10',
  total_prenhas: 12,
  vazias: 3,
  partos_proximos_30d: 4,
  atrasadas: 1,
  intervalo_entre_partos: { dias: 380, amostra: 5 },
  expostas: 20,
  expostas_prenhas: 12,
  alertas: [
    { tipo: 'PARTO_ATRASADO', animal_id: 'a1', brinco: '101', dias: 3, data: '2026-10-01' },
  ],
  ativas_total: 12,
  ativas_pagina: [],
  por_evento: {
    e1: {
      situacao: 'ATIVA',
      previsao_parto: '2027-07-18',
      dias_gestacao: 70,
      progresso: 24.1,
      atrasada: false,
      concepcao_estimada: false,
    },
  },
  por_dia: [
    { d: '2026-09-01', n: 2 },
    { d: '2026-10-01', n: 1 },
  ],
};

describe('reproducao via RPC reproducao_painel (REP-19)', () => {
  beforeEach(() => {
    tabelasConsultadas.length = 0;
    rpcChamadas.length = 0;
    rpcResposta = { data: painel, error: null };
  });

  it('usa a RPC: uma consulta da página de eventos + uma RPC, sem baixar o histórico', async () => {
    const r: any = await reproducao('t1', 'f1', 2, 2, {});
    expect(rpcChamadas).toHaveLength(1);
    expect(rpcChamadas[0].nome).toBe('reproducao_painel');
    expect(rpcChamadas[0].args).toMatchObject({ p_fazenda_id: 'f1', p_event_ids: ['e1', 'e2'] });
    // eventos_reprodutivos consultado uma única vez (a página), nada de "histórico completo"
    expect(tabelasConsultadas.filter((t) => t === 'eventos_reprodutivos')).toHaveLength(1);
    expect(r.totalCount).toBe(57);
    expect(r.meta.alertasRepro).toHaveLength(1);
    const cartoes = Object.fromEntries(r.stats.map((s: any) => [s.label, s.value]));
    expect(cartoes['Total Prenhas']).toBe('12');
    expect(cartoes['Partos Previstos (30d)']).toBe('4');
    expect(cartoes['Taxa de Prenhez']).toBe('60,0%');
    expect(cartoes['Intervalo Entre Partos']).toBe('380 d');
    // a linha com gestação ativa recebe previsão e progresso do servidor
    expect(r.data[0].diasGestacao).toBe(70);
    expect(r.data[0].previsaoParto).toBeInstanceOf(Date);
    expect(r.data[1].diasGestacao).toBe(0);
  });

  it('visão de partos pagina no servidor (limite e offset vão para a RPC)', async () => {
    rpcResposta = {
      data: {
        ...painel,
        ativas_total: 12,
        ativas_pagina: [
          {
            id: 'e1',
            previsao_parto: '2027-07-18',
            dias_gestacao: 70,
            progresso: 24.1,
            atrasada: false,
            concepcao_estimada: false,
          },
        ],
      },
      error: null,
    };
    const r: any = await reproducao('t1', 'f1', 3, 5, {
      visao: 'PARTOS',
      busca: '10',
      nearParto: true,
    });
    expect(rpcChamadas[0].args).toMatchObject({
      p_busca: '10',
      p_perto_parto: true,
      p_limite: 5,
      p_offset: 10,
    });
    expect(r.totalCount).toBe(12);
  });

  it('sem a função no banco (erro da RPC) cai no cálculo local e a tela continua', async () => {
    rpcResposta = { data: null, error: { message: 'function not found' } };
    const r: any = await reproducao('t1', 'f1', 1, 20, {});
    expect(r.stats.length).toBe(4);
    // o caminho antigo consulta o histórico (mais de uma leitura de eventos_reprodutivos)
    expect(tabelasConsultadas.filter((t) => t === 'eventos_reprodutivos').length).toBeGreaterThan(
      1
    );
  });
});
