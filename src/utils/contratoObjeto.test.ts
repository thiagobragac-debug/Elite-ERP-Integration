import { describe, it, expect } from 'vitest';
import {
  embutirObjeto,
  extrairObjeto,
  objetoDoContrato,
  colunasDoObjeto,
  type ObjetoContrato,
} from './contratoObjeto';

const objeto: ObjetoContrato = {
  produto: 'Boi gordo',
  quantidade: 330,
  unidade: '@',
  preco: 397.5,
  moeda: 'BRL',
  mecanismo: 'fixed',
};

describe('contratoObjeto', () => {
  it('ida e volta preserva objeto e cláusulas', () => {
    const gravado = embutirObjeto('Entrega no frigorífico em 30 dias.\nMulta de 2%.', objeto);
    const lido = extrairObjeto(gravado);
    expect(lido.objeto).toEqual(objeto);
    expect(lido.clausulas).toBe('Entrega no frigorífico em 30 dias.\nMulta de 2%.');
  });

  it('regravar não acumula a linha "Objeto:"', () => {
    const uma = embutirObjeto('Cláusula', objeto);
    const { clausulas, objeto: lido } = extrairObjeto(uma);
    const duas = embutirObjeto(clausulas, lido!);
    expect(duas).toBe(uma);
    expect(duas.match(/Objeto:/g)).toHaveLength(1);
  });

  it('sem produto nem volume grava só as cláusulas', () => {
    const vazio: ObjetoContrato = { ...objeto, produto: '', quantidade: 0, preco: 0 };
    expect(embutirObjeto('Só cláusulas', vazio)).toBe('Só cláusulas');
    expect(extrairObjeto('Só cláusulas')).toEqual({ clausulas: 'Só cláusulas', objeto: null });
  });

  it('descrição antiga (sem marca) é devolvida como cláusulas', () => {
    expect(extrairObjeto('Contrato antigo')).toEqual({
      clausulas: 'Contrato antigo',
      objeto: null,
    });
    expect(extrairObjeto(null)).toEqual({ clausulas: '', objeto: null });
  });

  it('marca corrompida não derruba a edição', () => {
    const r = extrairObjeto('texto\n[[objeto:{quebrado}]]');
    expect(r.objeto).toBeNull();
  });
});

describe('contratoObjeto - colunas', () => {
  const o: ObjetoContrato = {
    produto: 'Boi gordo',
    quantidade: 330,
    unidade: '@',
    preco: 315,
    moeda: 'BRL',
    mecanismo: 'fixed',
  };

  it('ida e volta pelas colunas', () => {
    const c = colunasDoObjeto(o);
    expect(objetoDoContrato({ ...c, descricao: 'x' })).toEqual(o);
  });

  it('contrato antigo (sem colunas) cai na marca da descrição', () => {
    expect(objetoDoContrato({ descricao: embutirObjeto('c', o) })).toEqual(o);
    expect(objetoDoContrato({ descricao: 'só texto' })).toBeNull();
  });

  it('colunas vazias não gravam zeros', () => {
    const c = colunasDoObjeto({ ...o, produto: ' ', quantidade: 0, preco: 0 });
    expect(c.produto_nome).toBeNull();
    expect(c.quantidade).toBeNull();
    expect(c.preco_unitario).toBeNull();
  });
});
