import { describe, it, expect } from 'vitest';
import {
  lerNumero,
  lerTextoDeSaldo,
  validarLinhas,
  produtosNovos,
  montarPayloadsSaldo,
  type LinhaSaldo,
  type ProdutoConhecido,
} from './saldoInicialEstoque';

const produtos: ProdutoConhecido[] = [
  { id: 'p1', nome: 'ZZ Milho Grão', unidade: 'kg', is_storable: true },
  { id: 'p2', nome: 'ZZ Vacina', unidade: 'dose', is_storable: true, controla_lote: true },
  { id: 'p3', nome: 'ZZ Mão de obra', unidade: 'h', is_storable: false },
  { id: 'p4', nome: 'ZZ Sal', unidade: 'kg', is_storable: true },
];
const depositos = [
  { id: 'd1', nome: 'Galpão Principal' },
  { id: 'd2', nome: 'Almoxarifado' },
];
const ctx = {
  produtos,
  depositos,
  saldosLancados: new Set<string>(['p4|d2|']),
  data: '2026-12-01',
  hoje: '2026-12-18',
};
const l = (
  produto: string,
  deposito: string,
  quantidade: string,
  custo: string,
  unidade = ''
): LinhaSaldo => ({
  chave: produto + deposito,
  produto,
  deposito,
  quantidade,
  custo,
  unidade,
});

describe('lerNumero', () => {
  it('entende formatos brasileiros e simples', () => {
    expect(lerNumero('1.234,56')).toBe(1234.56);
    expect(lerNumero('12,5')).toBe(12.5);
    expect(lerNumero('12.5')).toBe(12.5);
    expect(lerNumero('0.500')).toBe(0.5);
    expect(lerNumero('10.000')).toBe(10000);
    expect(lerNumero('R$ 3,10')).toBe(3.1);
    expect(lerNumero('')).toBeNaN();
    expect(lerNumero('abc')).toBeNaN();
  });
});

describe('lerTextoDeSaldo', () => {
  it('lê ponto e vírgula, ignora cabeçalho e linhas em branco', () => {
    const r = lerTextoDeSaldo(
      'produto;deposito;quantidade;custo\nZZ Sal;Galpão;10;2,5\n\nZZ Novo;Galpão;3;1;kg'
    );
    expect(r).toHaveLength(2);
    expect(r[0]).toMatchObject({
      produto: 'ZZ Sal',
      deposito: 'Galpão',
      quantidade: '10',
      custo: '2,5',
    });
    expect(r[1].unidade).toBe('kg');
  });
  it('lê tabulação (colado da planilha)', () => {
    const r = lerTextoDeSaldo('ZZ Sal\tGalpão\t10\t2,5');
    expect(r[0].quantidade).toBe('10');
    expect(r[0].custo).toBe('2,5');
  });
});

describe('validarLinhas', () => {
  it('aceita produto existente, ignora acento e caixa no nome', () => {
    const [v] = validarLinhas([l('zz milho grao', 'galpao principal', '1.500', '1,35')], ctx);
    expect(v.erro).toBeNull();
    expect(v.produtoId).toBe('p1');
    expect(v.depositoId).toBe('d1');
    expect(v.quantidade).toBe(1500);
  });
  it('produto desconhecido vira produto novo com unidade padrão', () => {
    const v = validarLinhas([l('ZZ Novo', 'Almoxarifado', '2', '5')], ctx);
    expect(v[0].erro).toBeNull();
    expect(v[0].produtoId).toBeNull();
    expect(produtosNovos(v)).toEqual([{ nome: 'ZZ Novo', unidade: 'un', controlaLote: false }]);
  });
  it('recusa quantidade, custo, depósito e data inválidos com mensagem clara', () => {
    expect(validarLinhas([l('ZZ Milho Grão', 'Almoxarifado', '0', '1')], ctx)[0].erro).toMatch(
      /quantidade/
    );
    expect(validarLinhas([l('ZZ Milho Grão', 'Almoxarifado', '1', '0')], ctx)[0].erro).toMatch(
      /custo/
    );
    expect(validarLinhas([l('ZZ Milho Grão', 'Outro', '1', '1')], ctx)[0].erro).toMatch(
      /Depósito não encontrado/
    );
    expect(validarLinhas([l('ZZ Milho Grão', '', '1', '1')], ctx)[0].erro).toMatch(
      /Informe o depósito/
    );
    expect(
      validarLinhas([l('ZZ Milho Grão', 'Almoxarifado', '1', '1')], {
        ...ctx,
        data: '2027-01-01',
      })[0].erro
    ).toMatch(/futuro/);
  });
  it('recusa serviço, item com lote e produto que já tem saldo inicial', () => {
    expect(validarLinhas([l('ZZ Mão de obra', 'Almoxarifado', '1', '1')], ctx)[0].erro).toMatch(
      /serviço/
    );
    expect(validarLinhas([l('ZZ Vacina', 'Almoxarifado', '1', '1')], ctx)[0].erro).toMatch(/lote/);
    expect(validarLinhas([l('ZZ Sal', 'Almoxarifado', '1', '1')], ctx)[0].erro).toMatch(
      /já foi lançado/
    );
  });
  it('acusa duplicidade do mesmo produto no mesmo depósito, mas aceita em outro depósito', () => {
    const r = validarLinhas(
      [
        l('ZZ Milho Grão', 'Almoxarifado', '1', '1'),
        l('zz milho grão', 'almoxarifado', '2', '1'),
        l('ZZ Milho Grão', 'Galpão Principal', '2', '1'),
      ],
      ctx
    );
    expect(r[0].erro).toBeNull();
    expect(r[1].erro).toMatch(/Repetido.*linha 1/);
    expect(r[2].erro).toBeNull();
  });
  it('ignora linhas vazias', () => {
    expect(validarLinhas([l('', '', '', '')], ctx)).toHaveLength(0);
  });
});

describe('montarPayloadsSaldo', () => {
  it('monta entradas com motivo de saldo inicial e usa o id do produto criado', () => {
    const v = validarLinhas(
      [l('ZZ Novo', 'Almoxarifado', '2', '5'), l('ZZ Milho Grão', 'Galpão Principal', '3', '1')],
      ctx
    );
    const p = montarPayloadsSaldo(v, new Map([['zz novo', 'pN']]), {
      data: '2026-12-01',
      tenantId: 't',
      fazendaId: 'f',
    });
    expect(p[0]).toMatchObject({
      produto_id: 'pN',
      deposito_id: 'd2',
      tipo: 'ENTRADA',
      motivo: 'Estoque inicial',
      custo_unitario: 5,
    });
    expect(p[1]).toMatchObject({
      produto_id: 'p1',
      deposito_id: 'd1',
      quantidade: 3,
      fazenda_id: 'f',
    });
  });
});
