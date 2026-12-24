import React from 'react';
import { render, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { vi } from 'vitest';
import { InsumoEntryTable, type InsumoItem } from './InsumoEntryTable';

// Respostas por tabela; `deParaRow` é o que a consulta do De-Para devolve.
const mock = vi.hoisted(() => ({
  produtos: [] as any[],
  deParaRow: null as any,
}));

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeTenantId: 'tenant-1' }),
}));

vi.mock('../../lib/supabase', () => {
  const chain = (table: string) => {
    const result = () => {
      if (table === 'produtos') {
        return { data: mock.produtos };
      }
      if (table === 'produto_fornecedor_de_para') {
        return { data: mock.deParaRow };
      }
      return { data: [] };
    };
    const q: any = {
      select: () => q,
      eq: () => q,
      in: () => q,
      is: () => q,
      order: () => q,
      range: () => Promise.resolve(result()),
      maybeSingle: () => Promise.resolve({ data: mock.deParaRow }),
      then: (resolve: any) => resolve(result()),
    };
    return q;
  };
  return { supabase: { from: (table: string) => chain(table) } };
});

const produto = (id: string, nome: string, ncm: string) => ({
  id,
  nome,
  unidade_medida: 'dose',
  preco_custo: 1,
  ncm,
  tipo: 'produto',
  is_storable: true,
});

const itemXml = (nome: string, ncm: string, codigo = 'FORN-1'): InsumoItem => ({
  id: 'i1',
  produto_id: '',
  nome,
  quantidade: 1,
  unidade: 'dose',
  preco_unitario: 1,
  despesa_adicional: 0,
  desconto: 0,
  deposito_id: '',
  total: 1,
  xml_product_code: codigo,
  xml_product_name: nome,
  xml_ncm: ncm,
  match_status: 'unmatched',
});

async function rodar(item: InsumoItem, supplierId?: string) {
  const onChange = vi.fn();
  render(<InsumoEntryTable items={[item]} onChange={onChange} supplierId={supplierId} />);
  await waitFor(() => expect(onChange).toHaveBeenCalled());
  return onChange.mock.calls[0][0][0] as InsumoItem;
}

describe('InsumoEntryTable: vínculo automático por NCM', () => {
  beforeEach(() => {
    mock.deParaRow = null;
    mock.produtos = [
      produto('p-brucelose', 'Vacina Brucelose B19', '3002.49.29'),
      produto('p-aftosa', 'Vacina Febre Aftosa Oleosa', '3002.49.29'),
      produto('p-sal', 'Sal Mineral 80', '2501.00.19'),
    ];
  });

  it('NCM repetido: escolhe pelo nome entre os de mesmo NCM e não confirma sozinho', async () => {
    const r = await rodar(itemXml('VACINA AFTOSA OLEOSA 50ML', '30024929'));
    expect(r.produto_id).toBe('p-aftosa');
    expect(r.match_status).not.toBe('confirmed');
    expect(r.match_source).toBe('ncm');
  });

  it('um único produto com o NCM mas nome diferente: sugestão fraca, nunca confirmado', async () => {
    const r = await rodar(itemXml('PRODUTO XPTO QUALQUER', '25010019'));
    expect(r.produto_id).toBe('p-sal');
    expect(r.match_status).toBe('weak');
  });

  it('De-Para salvo do fornecedor vence o NCM e é o único confirmado automático', async () => {
    mock.deParaRow = { internal_product_id: 'p-brucelose' };
    const r = await rodar(itemXml('VACINA AFTOSA OLEOSA 50ML', '30024929'), 'forn-1');
    expect(r.produto_id).toBe('p-brucelose');
    expect(r.match_status).toBe('confirmed');
    expect(r.match_source).toBe('de_para');
  });

  it('sem produto com o NCM: cai no casamento por nome', async () => {
    const r = await rodar(itemXml('SAL MINERAL 80 SACO', '99999999'));
    expect(r.produto_id).toBe('p-sal');
    expect(r.match_source).toBe('fuzzy');
  });
});
