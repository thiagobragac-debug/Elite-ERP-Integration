import { describe, it, expect } from 'vitest';
import { falhadasDaEstacao } from './EstacaoIndicadores';
import type { FatoMatriz } from '../../../../utils/estacaoMonta';

const m = (o: Partial<FatoMatriz>) =>
  ({ id: 'x', brinco: '1', data_saida: null, ...o }) as FatoMatriz;

describe('falhadasDaEstacao (REP-17)', () => {
  const lista = [
    m({ id: 'a', toque: 'Vazia' }),
    m({ id: 'b', toque: 'Prenha' }),
    m({ id: 'c', toque: null }),
    m({ id: 'd', toque: 'Vazia', data_saida: '2026-10-01' }),
  ];
  it('em andamento: só as vazias', () => {
    expect(falhadasDaEstacao(lista, false).map((x) => x.id)).toEqual(['a']);
  });
  it('encerrada: vazias e sem toque; quem saiu da estação não conta', () => {
    expect(falhadasDaEstacao(lista, true).map((x) => x.id)).toEqual(['a', 'c']);
  });
});
