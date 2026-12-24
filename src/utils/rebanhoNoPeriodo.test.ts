import { describe, expect, it } from 'vitest';
import {
  mesesEm,
  movimentosEntre,
  permanencias,
  presentesEm,
  sexoEIdade,
  type AnimalDoPeriodo,
} from './rebanhoNoPeriodo';

export const animal = (id: string, extra: Partial<AnimalDoPeriodo> = {}): AnimalDoPeriodo => ({
  id,
  sexo: 'M',
  data_nascimento: '2024-01-10',
  fazenda_id: 'A',
  status: 'ATIVO',
  origem: null,
  lote_compra_id: null,
  baixa_tipo: null,
  baixa_data: null,
  data_entrada: '2026-01-05',
  criado_em: '2026-01-05',
  atualizado_em: '2026-01-05',
  ...extra,
});
const tipos = (m: { tipo: string }[]) => m.map((x) => x.tipo);

describe('rebanho no período (REL-05)', () => {
  it('abre + entradas − saídas = fecha, e quem saiu no dia não conta no fechamento', () => {
    const t = permanencias(
      [
        animal('1'),
        animal('2', { status: 'VENDIDO', baixa_tipo: 'VENDA', baixa_data: '2026-06-30' }),
        animal('3', { status: 'MORTO', baixa_tipo: 'MORTE', baixa_data: '2026-03-01' }),
        animal('4', { origem: 'Nascido', data_entrada: null, data_nascimento: '2026-05-02' }),
        animal('5', { lote_compra_id: 'c', data_entrada: '2026-06-10' }),
        animal('6', { status: 'A_CHEGAR' }),
        animal('7', { status: 'EXCLUIDO' }),
      ],
      [],
      null
    );
    const m = movimentosEntre(t, '2026-02-01', '2026-06-30');
    expect(tipos(m).sort()).toEqual(['Compra', 'Morte', 'Nascimento', 'Venda']);
    expect(presentesEm(t, '2026-01-31')).toHaveLength(3);
    expect(presentesEm(t, '2026-06-30')).toHaveLength(3);
  });
  it('embarque e trânsito ainda são rebanho; baixado sem data sai no dia da última mudança', () => {
    const t = permanencias(
      [
        animal('1', { status: 'EM_TRANSITO' }),
        animal('2', { status: 'EM_EMBARQUE' }),
        animal('3', { status: 'VENDIDO', atualizado_em: '2026-04-01' }),
      ],
      [],
      null
    );
    expect(presentesEm(t, '2026-03-31')).toHaveLength(3);
    expect(presentesEm(t, '2026-04-01')).toHaveLength(2);
  });
  it('transferência é saída de uma fazenda, entrada na outra e nada no total da empresa', () => {
    const bichos = [animal('1', { fazenda_id: 'B' })];
    const mov = [{ animal_id: '1', dia: '2026-03-10', origem: 'A', destino: 'B' }];
    const entre = (f: string | null) =>
      movimentosEntre(permanencias(bichos, mov, f), '2026-02-01', '2026-12-31');
    expect(tipos(entre('A'))).toEqual(['Transferência enviada']);
    expect(tipos(entre('B'))).toEqual(['Transferência recebida']);
    expect(entre(null)).toEqual([]);
    expect(presentesEm(permanencias(bichos, mov, 'A'), '2026-03-09')).toHaveLength(1);
    expect(presentesEm(permanencias(bichos, mov, 'A'), '2026-03-10')).toHaveLength(0);
  });
  it('idade em meses completos na data do movimento', () => {
    expect(mesesEm('2024-01-31', '2025-01-30')).toBe(11);
    expect(mesesEm('2024-01-31', '2025-01-31')).toBe(12);
    expect(sexoEIdade('F', '2024-01-31', '2025-02-28')).toBe('Fêmea, 0 a 12 meses');
    expect(sexoEIdade('M', null, '2025-02-28')).toBe('Macho, sem idade');
  });
});
