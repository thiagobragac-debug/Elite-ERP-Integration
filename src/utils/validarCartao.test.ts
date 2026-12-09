import { describe, expect, it } from 'vitest';
import { luhnValido, validarCartao } from './validarCartao';

const hoje = new Date(2026, 11, 9);
const bom = {
  numero: '4000 0000 0000 0010',
  nome: 'MARIA DA SILVA',
  validade: '12/30',
  cvv: '123',
  telefone: '(11) 99999-8888',
  cep: '01310-100',
  rua: 'Avenida Paulista',
  numero_end: '1000',
  bairro: 'Bela Vista',
  cidade: 'São Paulo',
  uf: 'SP',
};

describe('validarCartao — erros de digitação aparecem na hora, em português', () => {
  it('cartão de teste do Pagar.me passa no Luhn e nos demais campos', () => {
    expect(luhnValido('4000000000000010')).toBe(true);
    expect(validarCartao(bom, hoje)).toBeNull();
  });

  it.each([
    [{ numero: '4000 0000 0000 0011' }, /Número do cartão/],
    [{ nome: 'MARIA' }, /nome completo/],
    [{ validade: '13/30' }, /Validade/],
    [{ validade: '1/3' }, /Validade/],
    [{ validade: '11/26' }, /vencido/],
    [{ cvv: '12' }, /segurança/],
    [{ telefone: '99999' }, /celular com DDD/],
    [{ cep: '0131' }, /CEP/],
    [{ numero_end: '' }, /número do endereço/],
    [{ rua: '' }, /Complete o endereço/],
    [{ uf: 'S' }, /Complete o endereço/],
  ])('%j é recusado antes de enviar', (troca, esperado) => {
    expect(validarCartao({ ...bom, ...troca }, hoje)).toMatch(esperado);
  });

  it('o mês de validade ainda vale até o fim do próprio mês', () => {
    expect(validarCartao({ ...bom, validade: '12/26' }, hoje)).toBeNull();
  });
});
