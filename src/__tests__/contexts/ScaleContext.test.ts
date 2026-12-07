import { describe, it, expect, vi } from 'vitest';
import {
  parseWeightString,
  makeLineBuffer,
  createStabilityDetector,
} from '../../contexts/ScaleContext';

describe('parseWeightString', () => {
  it('Tru-Test: firmware novo e antigo, com zeros à esquerda', () => {
    expect(parseWeightString('RW,0342.7,KG\r\n', 'TRUTEST')).toBe(342.7);
    expect(parseWeightString('WI,342.7,KG', 'TRUTEST')).toBe(342.7);
    expect(parseWeightString('RW0342.7KG', 'TRUTEST')).toBe(342.7);
    expect(parseWeightString('\x02RW0342.7KG\x03', 'TRUTEST')).toBe(342.7);
  });

  it('Gallagher, Coimma e Digistar', () => {
    expect(parseWeightString('$W,342.7,kg', 'GALLAGHER')).toBe(342.7);
    expect(parseWeightString('WT:342.7KG', 'COIMMA')).toBe(342.7);
    expect(parseWeightString('342.7', 'COIMMA')).toBe(342.7);
    expect(parseWeightString('P:342.7', 'DIGISTAR')).toBe(342.7);
  });

  it('descarta zero, ruído e valores fora de 5–1500 kg', () => {
    expect(parseWeightString('RW,0000.0,KG', 'TRUTEST')).toBeNull();
    expect(parseWeightString('RW,9999.0,KG', 'TRUTEST')).toBeNull();
    expect(parseWeightString('OK', 'OUTRO')).toBeNull();
  });

  it('não confunde número de brinco EID (15 dígitos) com peso', () => {
    expect(parseWeightString('982000123456789', 'OUTRO')).toBeNull();
  });
});

describe('makeLineBuffer', () => {
  it('junta pedaços de pacotes BLE e emite só linhas completas', () => {
    const onLine = vi.fn();
    const push = makeLineBuffer(onLine);
    push('RW,034');
    expect(onLine).not.toHaveBeenCalled(); // linha ainda incompleta
    push('2.7,KG\r'); // balança que termina só com \r
    expect(onLine).toHaveBeenCalledTimes(1);
    expect(onLine).toHaveBeenCalledWith('RW,0342.7,KG');
  });

  it('aceita \\r, \\n e \\r\\n como terminadores', () => {
    const onLine = vi.fn();
    const push = makeLineBuffer(onLine);
    push('A\rB\nC\r\nD');
    expect(onLine.mock.calls.map((c) => c[0])).toEqual(['A', 'B', 'C']);
  });
});

describe('createStabilityDetector', () => {
  it('só declara estável após 3 leituras próximas e uma vez por animal', () => {
    const d = createStabilityDetector();
    expect(d.push(300)).toBeNull();
    expect(d.push(310)).toBeNull(); // animal se mexendo
    expect(d.push(342.5)).toBeNull();
    expect(d.push(342.6)).toBeNull();
    expect(d.push(342.5)).toBe(342.5); // 3 leituras dentro de 0,2 kg
    expect(d.push(342.5)).toBeNull(); // mesmo animal: não repete
    expect(d.push(342.6)).toBeNull();
  });

  it('rearma quando entra outro animal (mudança > 2 kg)', () => {
    const d = createStabilityDetector();
    d.push(400);
    d.push(400);
    expect(d.push(400)).toBe(400);
    expect(d.push(250)).toBeNull(); // outro animal chegando
    expect(d.push(250.1)).toBeNull();
    expect(d.push(250)).toBe(250);
  });

  it('leitura oscilante nunca estabiliza', () => {
    const d = createStabilityDetector();
    for (const w of [300, 305, 299, 306, 301, 307]) {
      expect(d.push(w)).toBeNull();
    }
  });
});
