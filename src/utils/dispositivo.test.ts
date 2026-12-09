import { describe, expect, it } from 'vitest';
import { nomeDoDispositivo } from './dispositivo';

describe('nomeDoDispositivo', () => {
  it('reconhece navegador e sistema', () => {
    expect(
      nomeDoDispositivo(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36'
      )
    ).toBe('Chrome em Windows');
    expect(
      nomeDoDispositivo(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36 Edg/126.0'
      )
    ).toBe('Edge em Windows');
    expect(
      nomeDoDispositivo(
        'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile Safari/604.1'
      )
    ).toBe('Safari em iOS');
  });
  it('sem user-agent não inventa nada', () => {
    expect(nomeDoDispositivo(null)).toBe('Aparelho desconhecido');
  });
});
