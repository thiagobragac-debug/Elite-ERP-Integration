import { describe, it, expect, vi } from 'vitest';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));

import { resumirProtocolos } from './ProtocolManagement';

describe('resumirProtocolos (REP-19, regra igual à da RPC protocolos_resumo)', () => {
  const etapas = [
    { id: 'e1', ordem: 2, tipo_acao: 'ia', status: 'realizada' },
    { id: 'e0', ordem: 1, tipo_acao: 'inicio', status: 'realizada' },
  ];
  it('conta ativos e inseminadas; saída antes da IA e cancelado ficam fora', () => {
    const r = resumirProtocolos([
      {
        id: 'p1',
        status: 'ativo',
        protocolo_etapas: etapas,
        protocolo_animais: [
          { id: 'a1', status: 'ativo', resultado_final: 'Prenha' },
          { id: 'a2', status: 'ativo' },
          { id: 'a3', status: 'excluido', etapa_saida_id: 'e0' },
          { id: 'a4', status: 'excluido', etapa_saida_id: 'e1' },
        ],
      },
      {
        id: 'p2',
        status: 'cancelado',
        protocolo_etapas: etapas,
        protocolo_animais: [{ id: 'b1', status: 'ativo' }],
      },
    ] as never);
    expect(r.por_protocolo.p1).toEqual({ ativos: 2, total: 4 });
    expect(r.inseminadas).toBe(2);
    expect(r.prenhas).toBe(1);
  });
});
