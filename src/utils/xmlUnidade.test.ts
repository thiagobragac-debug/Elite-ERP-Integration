import { describe, it, expect } from 'vitest';
import { resolverUnidadeXml } from './xmlUnidade';

const embs = [{ id: 'e1', descricao: 'Saco 25 kg', fator: 25 }];

describe('resolverUnidadeXml (COM-16)', () => {
  it('mesma unidade: nada a converter', () => {
    expect(resolverUnidadeXml('KG', 'kg', embs)).toEqual({ igual: true });
  });
  it('SC vira a embalagem "Saco 25 kg"', () => {
    expect(resolverUnidadeXml('SC', 'KG', embs)).toEqual({
      embalagem_id: 'e1',
      embalagem_fator: 25,
      embalagem_nome: 'Saco 25 kg',
    });
  });
  it('TN em produto de kg usa fator 1000', () => {
    expect(resolverUnidadeXml('TN', 'KG', [])).toEqual({
      embalagem_fator: 1000,
      embalagem_nome: 'TN',
    });
  });
  it('SC sem embalagem cadastrada fica pendente', () => {
    expect(resolverUnidadeXml('SC', 'KG', [])).toEqual({ pendente: true });
  });
});
