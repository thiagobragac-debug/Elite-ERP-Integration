import { describe, expect, it } from 'vitest';
import { linkCampoDaMaquina } from './MachineQrLabel';

describe('linkCampoDaMaquina', () => {
  it('monta o link da tela de campo com a máquina', () => {
    expect(linkCampoDaMaquina('https://app.exemplo.com', 'abc-123')).toBe(
      'https://app.exemplo.com/frota/campo?maquina=abc-123'
    );
  });
});
