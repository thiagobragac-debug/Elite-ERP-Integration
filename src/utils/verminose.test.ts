import { describe, expect, it } from 'vitest';
import {
  filtrarVermes,
  itensDaAvaliacao,
  precisaAvaliar,
  resumoVermes,
  type SituacaoVermes,
} from './verminose';

const HOJE = '2026-12-25';
const linha = (id: string, p: Partial<SituacaoVermes> = {}): SituacaoVermes => ({
  animal_id: id,
  brinco: id.toUpperCase(),
  nome: null,
  categoria: 'Ovelha',
  lote_id: 'l1',
  lote: 'Matrizes',
  peso_atual: 45,
  situacao_reprodutiva: null,
  data_avaliacao: null,
  nota: null,
  opg: null,
  nota_anterior: null,
  notas_altas_6m: 0,
  doses_6m: 0,
  ultima_dose: null,
  tratar: false,
  descarte: false,
  ...p,
});
const linhas = [
  linha('a1', { data_avaliacao: '2026-12-20', nota: 4, tratar: true }),
  linha('a2', { data_avaliacao: '2026-12-20', nota: 1, lote_id: null, lote: null }),
  linha('a3', { data_avaliacao: '2026-11-24', nota: 3, descarte: true }),
  linha('a4'),
];

describe('controle de vermes', () => {
  it('avaliação vale 30 dias', () => {
    expect(precisaAvaliar(linha('x', { data_avaliacao: '2026-11-25' }), HOJE)).toBe(false);
    expect(precisaAvaliar(linha('x', { data_avaliacao: '2026-11-24' }), HOJE)).toBe(true);
    expect(precisaAvaliar(linha('x'), HOJE)).toBe(true);
  });

  it('totais dos cartões', () => {
    expect(resumoVermes(linhas, HOJE)).toEqual({
      total: 4,
      tratar: 1,
      avaliados: 2,
      descarte: 1,
      poupados: 1,
    });
  });

  it('filtros por situação, lote e busca', () => {
    const ids = (f: Partial<Parameters<typeof filtrarVermes>[1]>) =>
      filtrarVermes(linhas, { filtro: 'todos', loteId: '', busca: '', ...f }, HOJE).map(
        (l) => l.animal_id
      );
    expect(ids({})).toHaveLength(4);
    expect(ids({ filtro: 'tratar' })).toEqual(['a1']);
    expect(ids({ filtro: 'descarte' })).toEqual(['a3']);
    expect(ids({ filtro: 'sem_avaliacao' })).toEqual(['a3', 'a4']);
    expect(ids({ loteId: 'SEM_LOTE' })).toEqual(['a2']);
    expect(ids({ busca: ' a3 ' })).toEqual(['a3']);
  });

  it('envia só quem tem nota e barra contagem de ovos sozinha ou ilegível', () => {
    expect(itensDaAvaliacao(linhas, { a1: { nota: 3, opg: '1.200' }, a2: {} })).toEqual({
      itens: [{ animal_id: 'a1', nota: 3, opg: 1200 }],
      erro: null,
    });
    expect(itensDaAvaliacao(linhas, {}).erro).toMatch(/pelo menos um/);
    expect(itensDaAvaliacao(linhas, { a4: { opg: '500' } }).erro).toMatch(/A4/);
    expect(itensDaAvaliacao(linhas, { a4: { nota: 2, opg: 'muitos' } }).erro).toMatch(/só números/);
  });
});
