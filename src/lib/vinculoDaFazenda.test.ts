import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { clienteNaFazenda, filtroDeContas, semFazenda } from './vinculoDaFazenda';

describe('cadastro sem fazenda aparece na lista, com aviso', () => {
  it('sem nenhum vínculo é "sem fazenda"; com qualquer um deles, não', () => {
    expect(semFazenda({})).toBe(true);
    expect(semFazenda({ is_global: false, fazendas_vinculadas: [] })).toBe(true);
    expect(semFazenda({ is_global: true })).toBe(false);
    expect(semFazenda({ unidade_id: 'u' })).toBe(false);
    expect(semFazenda({ fazenda_id: 'f' })).toBe(false);
    expect(semFazenda({ fazendas_vinculadas: ['f'] })).toBe(false);
  });

  it('a lista da fazenda mostra os dela, os de todas e os sem fazenda; não os de outra', () => {
    expect(clienteNaFazenda({ fazendas_vinculadas: ['f'] }, 'f')).toBe(true);
    expect(clienteNaFazenda({ is_global: true }, 'f')).toBe(true);
    expect(clienteNaFazenda({ fazendas_vinculadas: null }, 'f')).toBe(true);
    expect(clienteNaFazenda({ fazendas_vinculadas: ['outra'] }, 'f')).toBe(false);
  });

  it('contas: a tela e o relatório usam a mesma regra do saldo', () => {
    expect(filtroDeContas('f', 'u')).toBe(
      'fazenda_id.eq.f,is_global.is.true,and(fazenda_id.is.null,unidade_id.is.null),unidade_id.eq.u'
    );
    expect(filtroDeContas('f')).not.toContain('unidade_id.eq');
    for (const a of [
      'src/pages/Finance/BankAccounts.tsx',
      'src/hooks/report-handlers/financeiro.ts',
    ]) {
      expect(readFileSync(a, 'utf8'), a).toContain('filtroDeContas(');
    }
  });
});
