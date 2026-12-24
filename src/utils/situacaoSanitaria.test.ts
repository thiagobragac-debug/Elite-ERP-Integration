import { describe, expect, it } from 'vitest';
import { situacaoSanitaria } from './situacaoSanitaria';

const livre = { em_carencia_abate: false, carencia_abate_ate: null };
const presa = { em_carencia_abate: true, carencia_abate_ate: '2027-01-27' };
const s = (
  status: string,
  carencia: typeof livre | typeof presa | null | undefined,
  falhou = false
) => situacaoSanitaria({ status, carencia: carencia as any, falhou, prontoParaAbate: false });

describe('situação sanitária na ficha do animal', () => {
  it('animal em quarentena e em carência mostra a carência', () => {
    expect(s('QUARENTENA', presa)).toMatchObject({
      status: 'carencia',
      valor: 'BLOQUEADO',
      text: 'Em carência até 27/01/2027, em quarentena',
    });
  });
  it('sem resposta do servidor, nunca diz liberado', () => {
    for (const r of [
      s('ATIVO', undefined),
      s('ATIVO', livre, true),
      s('ATIVO', null),
      s('QUARENTENA', null),
    ]) {
      expect(r.status).toBe('desconhecida');
      expect(r.valor).not.toBe('LIBERADO');
    }
  });
  it('quarentena não é liberado; vendido fica fora; conferido e livre é liberado', () => {
    expect(s('QUARENTENA', livre).valor).toBe('EM QUARENTENA');
    expect(s('VENDIDO', null).status).toBe('fora');
    expect(s('ATIVO', livre).valor).toBe('LIBERADO');
  });
});
