import { describe, it, expect } from 'vitest';
import { chaveCochoDia, comNotaNoQuadro, comSobraNoQuadro } from './cochoOffline';
import type { CochoDia, CochoLote } from '../utils/cocho';

const lote = (id: string, extra: Partial<CochoLote> = {}): CochoLote =>
  ({
    lote_id: id,
    nome: id,
    confinado: true,
    cabecas: 10,
    peso_medio: 400,
    base: null,
    leitura: null,
    leitura_do_dia: null,
    em_manejo_de_cocho: true,
    hoje: {
      tratos: 0,
      numeros: [],
      previsto_kg: null,
      fornecido_kg: 0,
      fornecido_com_previsto_kg: null,
    },
    ultimo_trato: null,
    ...extra,
  }) as CochoLote;

const quadro = (): CochoDia => ({
  data: '2026-12-16',
  resumo: { previsto_kg: 0, fornecido_kg: 0, eficiencia_pct: null, sobra_pct: null },
  lotes: [
    lote('a'),
    lote('b', {
      ultimo_trato: {
        trato_id: 'tr',
        data: '2026-12-15',
        numero_trato: 1,
        fornecido_kg: 100,
        sobra_kg: null,
      },
    }),
  ],
});

describe('quadro do cocho guardado no aparelho', () => {
  it('a chave separa empresa, fazenda e dia', () => {
    expect(chaveCochoDia('t', 'f', '2026-12-16')).not.toBe(chaveCochoDia('t', 'f', '2026-12-15'));
    expect(chaveCochoDia('t', 'f', '2026-12-16')).not.toBe(chaveCochoDia('t', 'g', '2026-12-16'));
    expect(chaveCochoDia('t', null, '2026-12-16')).toContain('2026-12-16');
  });

  it('a nota guardada aparece só no lote certo, sem mexer no original', () => {
    const q = quadro();
    const novo = comNotaNoQuadro(q, 'a', { nota: 3, ajuste_pct: 5, observacao: null });
    expect(novo.lotes[0].leitura_do_dia).toEqual({ nota: 3, ajuste_pct: 5, observacao: null });
    expect(novo.lotes[1].leitura_do_dia).toBeNull();
    expect(q.lotes[0].leitura_do_dia).toBeNull();
  });

  it('a sobra guardada vai para o trato certo; null limpa', () => {
    const novo = comSobraNoQuadro(quadro(), 'tr', 12);
    expect(novo.lotes[1].ultimo_trato?.sobra_kg).toBe(12);
    expect(comSobraNoQuadro(novo, 'tr', null).lotes[1].ultimo_trato?.sobra_kg).toBeNull();
    expect(comSobraNoQuadro(quadro(), 'outro', 5).lotes[1].ultimo_trato?.sobra_kg).toBeNull();
  });
});
