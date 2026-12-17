import { describe, expect, it } from 'vitest';
import { agruparRendimento, SEM_ORIGEM } from './rendimentoAbate';

describe('agruparRendimento (ROM-04)', () => {
  const linhas = [
    {
      lote_nome: 'A',
      fornecedor_nome: 'F1',
      peso_embarque: 400,
      peso_carcaca_kg: 220,
      valor_bruto: 4400,
    },
    {
      lote_nome: 'A',
      fornecedor_nome: 'F2',
      peso_embarque: '600',
      peso_carcaca_kg: '300',
      valor_bruto: '6000',
    },
    {
      lote_nome: null,
      fornecedor_nome: null,
      peso_embarque: 500,
      peso_carcaca_kg: 250,
      valor_bruto: null,
    },
  ];
  it('pondera o rendimento pelo peso, não pela média dos animais', () => {
    const g = agruparRendimento(linhas, 'lote').find((x) => x.nome === 'A')!;
    expect(g.cabecas).toBe(2);
    expect(g.rendimentoPct).toBe(52);
    expect(g.valorBruto).toBe(10400);
  });
  it('agrupa por fornecedor e separa o que não tem origem', () => {
    const gs = agruparRendimento(linhas, 'fornecedor');
    expect(gs.map((x) => x.nome).sort()).toEqual(['F1', 'F2', SEM_ORIGEM].sort());
    expect(gs[0].nome).toBe('F1');
  });
  it('sem peso de embarque o rendimento fica nulo', () => {
    const [g] = agruparRendimento([{ peso_embarque: 0, peso_carcaca_kg: 10 }], 'lote');
    expect(g.rendimentoPct).toBeNull();
  });
});
