import React from 'react';
import { readFileSync } from 'node:fs';
import { describe, it, expect, vi, beforeEach } from 'vitest';

const h = vi.hoisted(() => ({ parceiros: [] as { id: string }[] }));
vi.mock('../../lib/supabase', () => {
  const consulta: any = {
    select: () => consulta,
    eq: () => consulta,
    ilike: () => consulta,
    limit: () => Promise.resolve({ data: h.parceiros, error: null }),
  };
  return { supabase: { from: () => consulta } };
});

import {
  contemTermo,
  dentroDoPeriodo,
  filtrarFornecedores,
  filtroNumeroOuParceiro,
  pedidoAtrasado,
  TETO_VOLUME,
} from '../../pages/Purchasing/utils/filtrosCompras';
import { documentoDeOrigem, podeEstornarPelaTela } from '../../lib/estoqueDeposito';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { comprasRoutes } from '../../routes/ComprasRoutes';

const ler = (arquivo: string) => readFileSync(arquivo, 'utf8');
const COMPRAS = 'src/pages/Purchasing';

describe('campo que aparece no formulário de compras é gravado (G3)', () => {
  it.each([
    ['PurchaseOrderForm', 'PurchaseOrder', 'data'],
    ['PurchaseRequestForm', 'PurchaseRequest', 'formData'],
    ['QuotationForm', 'QuotationMap', 'formData'],
    ['SupplierForm', 'SupplierManagement', 'formData'],
  ])('%s', (formulario, tela, variavel) => {
    const codigo = ler(`src/components/Forms/${formulario}.tsx`);
    const gravacao = ler(`${COMPRAS}/${tela}.tsx`);
    const campos = new Set(
      [...codigo.matchAll(/(?:value|checked)=\{(?:!!)?formData\.(\w+)/g)].map((m) => m[1])
    );
    // A empresa só filtra os depósitos dos itens, e o rótulo diz isso.
    if (campos.delete('company_id')) {
      expect(codigo).toContain('Empresa (filtra os depósitos dos itens)');
    }
    expect(campos.size).toBeGreaterThan(2);
    const semGravar = [...campos].filter(
      (c) => !new RegExp(`\\b${variavel}\\.${c}(_id)?\\b`).test(gravacao)
    );
    expect(semGravar).toEqual([]);
  });
});

describe('filtros de compras (promessa da tela)', () => {
  beforeEach(() => {
    h.parceiros = [];
  });

  it('procura por número ou fornecedor, sem deixar a busca quebrar o filtro', async () => {
    expect(await filtroNumeroOuParceiro('t', '  ', 'numero_pedido')).toBeNull();
    expect(await filtroNumeroOuParceiro('t', 'a,b(c)', 'numero_nota')).toBe(
      'numero_nota.ilike.%a b c%'
    );
    h.parceiros = [{ id: 'p1' }, { id: 'p2' }];
    expect(await filtroNumeroOuParceiro('t', 'Agro', 'numero_pedido')).toBe(
      'numero_pedido.ilike.%Agro%,fornecedor_id.in.(p1,p2)'
    );
  });

  it('atraso: só pedido em aberto, e quem vence hoje está no prazo', () => {
    const p = { status: 'ordered', previsao_entrega: '2027-05-10' };
    expect(pedidoAtrasado(p, '2027-05-10')).toBe(false);
    expect(pedidoAtrasado(p, '2027-05-11')).toBe(true);
    expect(pedidoAtrasado({ ...p, status: 'received' }, '2027-05-11')).toBe(false);
    expect(pedidoAtrasado({ ...p, status: 'cancelled' }, '2027-05-11')).toBe(false);
  });

  it('período inclui o último dia inteiro, no horário de Brasília', () => {
    expect(dentroDoPeriodo('2027-05-10T20:00:00Z', '2027-05-10', '2027-05-10')).toBe(true);
    expect(dentroDoPeriodo('2027-05-11T01:00:00Z', '', '2027-05-10')).toBe(true);
    expect(dentroDoPeriodo('2027-05-11T12:00:00Z', '', '2027-05-10')).toBe(false);
  });

  it('fornecedores: busca, categoria, situação e volume', () => {
    const lista = [
      { nome: 'Agro Sul', categoria: 'Ração', status: 'ATIVO', totalSpend: 2000000 },
      { nome: 'Posto Norte', categoria: 'Diesel', status: 'BLOQUEADO', totalSpend: 10 },
    ];
    const f = { busca: '', status: 'all', categories: [] as string[], maxSpend: TETO_VOLUME };
    const nomes = (x: Partial<typeof f>) =>
      filtrarFornecedores(lista, { ...f, ...x }).map((s) => s.nome);
    expect(nomes({})).toHaveLength(2); // no topo, o volume não esconde ninguém
    expect(nomes({ busca: 'raç' })).toEqual(['Agro Sul']);
    expect(nomes({ categories: ['Diesel'] })).toEqual(['Posto Norte']);
    expect(nomes({ status: 'BLOQUEADO' })).toEqual(['Posto Norte']);
    expect(nomes({ maxSpend: 50000 })).toEqual(['Posto Norte']);
    expect(contemTermo('x', [null, undefined])).toBe(false);
  });

  it('nenhum painel de filtro oferece lista de nomes inventada', () => {
    for (const modal of [
      'PurchasingFilterModal',
      'SupplierFilterModal',
      'PurchaseRequestFilterModal',
    ]) {
      expect(ler(`${COMPRAS}/components/${modal}.tsx`)).not.toMatch(
        /const (suppliers|categories|departments) = \[/
      );
    }
  });
});

describe('cotação com pedido cancelado volta a ficar livre (G13)', () => {
  it('a procura do pedido da cotação ignora os cancelados', () => {
    expect(ler(`${COMPRAS}/QuotationMap.tsx`)).toContain(
      ".not('status', 'in', '(cancelled,canceled,rejected)')"
    );
  });
});

describe('nota de entrada para quem só tem Financeiro', () => {
  it('a rota da nota fica fora da guarda geral de Compras', () => {
    const filhas = React.Children.toArray(
      comprasRoutes.props.children
    ) as React.ReactElement<any>[];
    expect(filhas.some((r) => r.props.path === 'nota')).toBe(true);
    // as outras telas continuam dentro da guarda
    expect(filhas.some((r) => r.props.path === 'pedido')).toBe(false);
    const guarda = filhas.find((r) => !r.props.path)!;
    expect(guarda.props.element.props.permission).toBe('compras');
  });
});

describe('estoque', () => {
  it('devolução ao fornecedor não oferece estorno', () => {
    const mov = { origem: 'DEVOLUCAO_COMPRA', origem_destino: 'Devolução NF 1' } as any;
    expect(podeEstornarPelaTela(mov)).toBe(false);
    expect(documentoDeOrigem(mov)).toEqual({ modulo: 'Compras', semEstorno: true });
  });

  it('data futura tem recado claro', () => {
    expect(traduzErroEstoque('DATA_FUTURA: x')).toContain('está no futuro');
  });

  it('exportação de Movimentações usa a mesma busca da lista', () => {
    const codigo = ler('src/pages/Inventory/MovementManagement.tsx');
    expect(codigo.match(/await filtroDaBusca\(\)/g)).toHaveLength(2);
  });

  it('reposição usa a mesma regra de mínimo do painel (G11)', () => {
    const sql = ler('supabase/migrations/20270505120000_reposicao_regra_unica.sql');
    expect(sql).toMatch(/NOT d\.de_terceiros/i);
    expect(sql).toMatch(/'cancelled'/);
    expect(sql).toMatch(/v_r\.saldo <= v_r\.gatilho/);
  });

  it('transferência respeita a data, o mês fechado das duas fazendas e recusa data futura (G12)', () => {
    const sql = ler('supabase/migrations/20270505130000_transferencia_com_data.sql');
    expect(sql).toContain('DATA_FUTURA');
    expect(
      sql.match(/PERFORM\s+public\.fn_periodo_contabil_exigir/gi)?.length
    ).toBeGreaterThanOrEqual(2);
  });
});
