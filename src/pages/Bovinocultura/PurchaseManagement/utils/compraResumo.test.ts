import { describe, expect, it } from 'vitest';
import { htmlImpressaoCompra, montarResumoCompra } from './compraResumo';

const compra = {
  parceiro: { nome: 'Fazenda Boa Vista' },
  fazenda_destino: { nome: 'Santa Clara' },
  nota_fiscal: '1234',
  gta_numero: 'A1B2C3',
  data_compra: '2026-12-01',
  status: 'CONCLUIDO',
  quantidade_cabecas: 20,
  valor_total: 100000,
  preco_arroba: 300,
  peso_total_kg: 8000,
  quebra_transporte_pct: 2.5,
  mortos_transporte: 0,
};

describe('montarResumoCompra', () => {
  it('monta seções com os valores formatados e omite o que não existe', () => {
    const s = montarResumoCompra(compra);
    const todas = s.flatMap((x) => x.linhas);
    const get = (r: string) => todas.find((l) => l.rotulo === r)?.valor;
    expect(get('Fornecedor')).toBe('Fazenda Boa Vista');
    expect(get('Status')).toBe('Concluído');
    expect(get('Cabeças')).toBe('20');
    expect(get('Data da compra')).toBe('01/12/2026');
    expect(get('Quebra no transporte')).toBe('2,5%');
    // valor por cabeça = 100000 / 20
    expect(get('Valor por cabeça')).toContain('5.000,00');
    // sem mortos e sem corretor: não aparecem
    expect(get('Mortos no transporte')).toBeUndefined();
    expect(get('Corretor')).toBeUndefined();
    // seção sem nenhum dado some
    expect(s.find((x) => x.titulo === 'Observações')).toBeUndefined();
  });

  it('valores monetários zerados (campo opcional no padrão 0) não viram linha', () => {
    const l = montarResumoCompra({
      ...compra,
      comissao_corretor: 0,
      valor_desconto: '0.00',
      valor_frete: 0,
    }).flatMap((x) => x.linhas);
    expect(l.find((x) => x.rotulo === 'Comissão do corretor')).toBeUndefined();
    expect(l.find((x) => x.rotulo === 'Desconto')).toBeUndefined();
    expect(l.find((x) => x.rotulo === 'Frete')).toBeUndefined();
  });

  it('compra nula devolve lista vazia', () => {
    expect(montarResumoCompra(null)).toEqual([]);
  });

  it('aceita relação devolvida como lista', () => {
    const s = montarResumoCompra({ ...compra, parceiro: [{ nome: 'Lista' }] });
    expect(s.flatMap((x) => x.linhas).find((l) => l.rotulo === 'Fornecedor')?.valor).toBe('Lista');
  });
});

describe('htmlImpressaoCompra', () => {
  it('escapa texto digitado (sem injeção de HTML)', () => {
    const html = htmlImpressaoCompra({
      ...compra,
      parceiro: { nome: '<script>alert(1)</script>' },
      observacoes: 'a & b "c"',
    });
    expect(html).not.toContain('<script>alert');
    expect(html).toContain('&lt;script&gt;');
    expect(html).toContain('a &amp; b &quot;c&quot;');
  });
});
