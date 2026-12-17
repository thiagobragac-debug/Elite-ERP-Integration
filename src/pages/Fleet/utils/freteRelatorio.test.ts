import { describe, expect, it } from 'vitest';
import type { Frete } from '../hooks/useFreights';
import { agruparFretes, custoPorCabeca, custoPorUso } from './freteRelatorio';

const f = (o: Partial<Frete>): Frete =>
  ({ tipo: 'COMPRA', cabecas: null, uso: null, custo_total: 0, valor_cobrado: 0, ...o }) as Frete;

describe('relatório de fretes', () => {
  it('custo por cabeça ignora o frete sem cabeças informadas', () => {
    const [l] = agruparFretes(
      [f({ cabecas: 40, custo_total: 2000 }), f({ cabecas: null, custo_total: 3000 })],
      () => 'x'
    );
    expect(l.custo).toBe(5000);
    expect(custoPorCabeca(l)).toBe(50); // 2000 ÷ 40, não 5000 ÷ 40
  });
  it('sem nenhuma cabeça informada não há custo por cabeça', () => {
    const [l] = agruparFretes([f({ custo_total: 900 })], () => 'x');
    expect(custoPorCabeca(l)).toBeNull();
  });
  it('km e horas não se misturam: cada caminhão tem a própria unidade', () => {
    const linhas = agruparFretes(
      [
        f({ maquina_nome: 'Caminhão A', uso: 200, custo_total: 1000 } as Partial<Frete>),
        f({ maquina_nome: 'Trator B', uso: 10, custo_total: 500 } as Partial<Frete>),
      ],
      (x) => x.maquina_nome as string,
      (x) => (x.maquina_nome === 'Caminhão A' ? 'km' : 'h')
    );
    const a = linhas.find((l) => l.chave === 'Caminhão A')!;
    const b = linhas.find((l) => l.chave === 'Trator B')!;
    expect([a.unidade, custoPorUso(a)]).toEqual(['km', 5]);
    expect([b.unidade, custoPorUso(b)]).toEqual(['h', 50]);
  });
  it('sem medidor conhecido não calcula R$ por uso', () => {
    const [l] = agruparFretes([f({ uso: 50, custo_total: 500 })], () => 'x');
    expect(custoPorUso(l)).toBeNull();
  });
});
