import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

/** A liberação roda uma vez por dia; quem grava algo que muda a quarentena precisa pedir nova conferência. */
describe('gravações que mudam a quarentena pedem nova conferência', () => {
  it.each([
    ['src/pages/Bovinocultura/AnimalManagement.tsx', 1],
    ['src/pages/Bovinocultura/PurchaseManagement/index.tsx', 1],
    ['src/pages/Bovinocultura/HealthManagement.tsx', 2],
    ['src/lib/offlineJobHandlers.ts', 1],
  ])('%s', (arquivo, vezes) => {
    const codigo = readFileSync(arquivo, 'utf8');
    expect(codigo.split("esquecer('quarentena')").length - 1).toBeGreaterThanOrEqual(vezes);
  });
});
