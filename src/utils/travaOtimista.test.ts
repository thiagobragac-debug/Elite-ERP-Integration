import { describe, expect, it } from 'vitest';
import { exigirLinhaAtualizada, MSG_CONFLITO_EDICAO } from './travaOtimista';

describe('exigirLinhaAtualizada', () => {
  it('avisa quando nada foi atualizado e havia versão lida', () => {
    expect(() => exigirLinhaAtualizada([], '2026-01-01T00:00:00+00:00')).toThrow(
      MSG_CONFLITO_EDICAO
    );
    expect(() => exigirLinhaAtualizada(null, '2026-01-01T00:00:00+00:00')).toThrow(
      MSG_CONFLITO_EDICAO
    );
  });
  it('não avisa quando atualizou ou quando não havia versão lida', () => {
    expect(() => exigirLinhaAtualizada([{ id: 1 }], '2026-01-01T00:00:00+00:00')).not.toThrow();
    expect(() => exigirLinhaAtualizada([], null)).not.toThrow();
  });
});
