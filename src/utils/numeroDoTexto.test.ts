import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../__tests__/arquivosDoCodigo';
import { readFileSync } from 'node:fs';
import { numeroDoTexto, textoDeNumero } from './numeroDoTexto';

describe('número vindo de texto', () => {
  it('não multiplica por cem quando o texto usa vírgula', () => {
    expect(numeroDoTexto('10,00 ha')).toBe(10);
    expect(numeroDoTexto('1.250,75 ha')).toBe(1250.75);
    expect(numeroDoTexto('0,84 UA')).toBe(0.84);
    expect(numeroDoTexto('-3,2')).toBe(-3.2);
  });
  it('mantém número e texto com ponto decimal', () => {
    expect(textoDeNumero(482.5)).toBe('482.5');
    expect(textoDeNumero('10.5 kg')).toBe('10.5');
    expect(textoDeNumero(null)).toBe('');
    expect(numeroDoTexto('---')).toBeNaN();
  });
  it('trava: ninguém apaga a vírgula de um número formatado', () => {
    const erradas = arquivosDoCodigo('src').filter((a) =>
      /replace\(\s*\/\[\^(\\d|0-9)\.-?\]\/g/.test(readFileSync(a, 'utf8'))
    );
    expect(erradas).toEqual([]);
  });
});
