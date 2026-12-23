import { describe, expect, it } from 'vitest';
import { fichaParaItens, type FichaCiclo } from './fichaCiclo';

const base: FichaCiclo = {
  curral: 'Curral 1',
  status: 'active',
  data_inicio: '2026-12-01',
  data_fim: null,
  dias: 10,
  dof_alvo: 100,
  cabecas_entrada: 2,
  cabecas_saida: null,
  mortes: 1,
  peso_entrada: 380,
  peso_final: null,
  gmd_realizado: null,
  custo_alimentacao: 150,
  tratos: 3,
  kg_fornecidos: 300,
  eventos: [
    {
      data: '2026-12-06',
      tipo: 'trato',
      titulo: 'Trato 1/2',
      detalhe: '100 kg fornecidos',
      valor: 50,
    },
    {
      data: '2026-12-15',
      tipo: 'morte',
      titulo: 'Morte',
      detalhe: 'ZZ-2 — Timpanismo',
      valor: null,
    },
  ],
};

describe('fichaParaItens', () => {
  it('traz resumo com custo e os eventos em ordem', () => {
    const itens = fichaParaItens(base);
    expect(itens).toHaveLength(3);
    expect(itens[0].subtitle).toContain('10 dias de cocho (meta 100)');
    expect(itens[0].value).toContain('150,00');
    expect(itens[1].value).toContain('50,00');
    expect(itens[2].status).toBe('warning');
  });
  it('conta as mortes dos eventos quando a coluna está atrasada', () => {
    const itens = fichaParaItens({ ...base, mortes: 0 });
    expect(itens[0].subtitle).toContain('1 mortes');
  });
  it('ciclo encerrado ganha o item de fechamento', () => {
    const itens = fichaParaItens({
      ...base,
      status: 'archived',
      data_fim: '2026-12-20',
      peso_final: 520,
      gmd_realizado: 1.4,
    });
    expect(itens[itens.length - 1].title).toBe('Fechamento do lote');
    expect(itens[itens.length - 1].subtitle).toContain('1,40');
  });
});
