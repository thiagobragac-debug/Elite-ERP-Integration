import { describe, it, expect } from 'vitest';
import { montarPosicaoAdiantamentos } from './posicaoAdiantamentos';

const ad = (o: object) => ({
  id: 'a',
  tipo: 'CLIENTE' as const,
  origem: 'DINHEIRO',
  valor: 1000,
  data: '2026-03-01',
  status: 'ABERTO',
  parceiro: { nome: 'X', cnpj_cpf: '1' },
  ...o,
});

describe('posição de adiantamentos na data', () => {
  it('desconta só compensações feitas até a data e não estornadas', () => {
    const r = montarPosicaoAdiantamentos({
      adiantamentos: [ad({})],
      compensacoes: [
        { adiantamento_id: 'a', valor: 300, data: '2026-03-10', estornada: false },
        { adiantamento_id: 'a', valor: 200, data: '2026-05-10', estornada: false },
        { adiantamento_id: 'a', valor: 100, data: '2026-03-12', estornada: true },
      ],
      ate: '2026-04-30',
    });
    expect(r.linhas[0].Saldo_na_data).toBe(700);
    expect(r.totalClientes).toBe(700);
  });

  it('ignora cancelados, futuros e totalmente compensados; separa cliente e fornecedor', () => {
    const r = montarPosicaoAdiantamentos({
      adiantamentos: [
        ad({ id: '1', status: 'CANCELADO' }),
        ad({ id: '2', data: '2026-06-01' }),
        ad({ id: '3', valor: 50 }),
        ad({ id: '4', tipo: 'FORNECEDOR', valor: 80 }),
      ],
      compensacoes: [{ adiantamento_id: '3', valor: 50, data: '2026-03-02', estornada: false }],
      ate: '2026-04-30',
      contaFornecedores: '1.1.3.01',
    });
    expect(r.linhas).toHaveLength(1);
    expect(r.totalClientes).toBe(0);
    expect(r.totalFornecedores).toBe(80);
    expect(r.linhas[0].Conta_contabil).toBe('1.1.3.01');
  });
});
