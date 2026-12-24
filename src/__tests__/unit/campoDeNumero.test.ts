import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

// `type="number"` lê "10.000" como 10 e apaga "1.234,56". Dinheiro, peso e quantidade usam CampoNumero ou CampoMoeda.
const PODE = [
  'src/pages/Inventory/AuditManagement.tsx', // percentual inteiro de 0 a 100
  'src/pages/Inventory/InventarioRotativo.tsx', // dias, 1 a 730
  'src/components/Modals/ReformaCreditoModal.tsx', // ano
  'src/components/Form/CampoNumero.tsx',
];

describe('campo de número', () => {
  it('nenhuma tela volta a usar type="number"', () => {
    const achados = arquivosDoCodigo('src')
      .map((f) => f.replace(/\\/g, '/'))
      .filter((f) => f.endsWith('.tsx') && !/\.test\./.test(f) && !PODE.some((p) => f.endsWith(p)))
      .filter((f) => /<input\b[^>]*?type="number"/s.test(readFileSync(f, 'utf8')));
    expect(achados).toEqual([]);
  });
});
