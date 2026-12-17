import { describe, expect, it } from 'vitest';
import { bytesParaGb, formatarBytes } from './armazenamento';

describe('armazenamento em uso', () => {
  it('escolhe a unidade pelo tamanho', () => {
    expect(formatarBytes(512)).toBe('512 bytes');
    expect(formatarBytes(6348)).toBe('6,2 KB');
    expect(formatarBytes(3 * 1024 ** 2)).toBe('3 MB');
    expect(formatarBytes(340 * 1024 ** 2)).toBe('340 MB');
    expect(formatarBytes(1.5 * 1024 ** 3)).toBe('1,5 GB');
  });
  it('sem arquivo ou valor inválido', () => {
    expect(formatarBytes(0)).toBe('0 MB');
    expect(formatarBytes(Number.NaN)).toBe('0 MB');
  });
  it('percentual do limite usa GB sem arredondar', () => {
    expect((bytesParaGb(4.5 * 1024 ** 3) / 5) * 100).toBeCloseTo(90);
  });
});
