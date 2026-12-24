import { describe, expect, it } from 'vitest';
import { notaDoRomaneio } from './notaDoRomaneio';

const venda = { status: 'Embarcado', tipo_destino: 'VENDA', valor_estimado: 100000 };
const acertada = {
  ...venda,
  acerto_data: '2026-12-20',
  valor_bruto: 110000,
  valor_bonificacoes: 1000,
  valor_funrural: 1650,
};

describe('nota do romaneio (ROM-05)', () => {
  it('no embarque sai pelo valor estimado', () => {
    expect(notaDoRomaneio(venda, [])).toEqual({ tipo: 'EMBARQUE', valor: 100000, funrural: 0 });
  });
  it('depois do acerto sai pelo bruto mais bonificações, com o Funrural', () => {
    expect(notaDoRomaneio(acertada, [])).toEqual({ tipo: 'ACERTO', valor: 111000, funrural: 1650 });
  });
  it('nota do embarque menor que o acerto: só o complemento', () => {
    expect(notaDoRomaneio(acertada, [{ valor_total: 100000 }])).toEqual({
      tipo: 'COMPLEMENTO',
      valor: 11000,
      funrural: 1650,
    });
  });
  it('não emite duas vezes, nem sem valor, nem cancelado, nem transferência', () => {
    expect(notaDoRomaneio(venda, [{ valor_total: 100000 }]).tipo).toBe('NENHUMA');
    expect(notaDoRomaneio(acertada, [{ valor_total: 111000 }]).tipo).toBe('NENHUMA');
    expect(notaDoRomaneio({ ...venda, valor_estimado: null }, []).tipo).toBe('NENHUMA');
    expect(notaDoRomaneio({ ...venda, status: 'Cancelado' }, []).tipo).toBe('NENHUMA');
    expect(notaDoRomaneio({ ...venda, tipo_destino: 'TRANSFERENCIA' }, []).tipo).toBe('NENHUMA');
  });
});
