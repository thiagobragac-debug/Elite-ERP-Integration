import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const PASTA = join(process.cwd(), 'src/pages/Bovinocultura');
/** Telas do Rebanho sem seletor, e por quê. */
const SEM_SELETOR: Record<string, string> = {
  'PastureManagement.tsx': 'o pasto mistura criações',
  'AnimalDetail.tsx': 'um animal só',
  'ProtocolDetail.tsx': 'um protocolo só',
};

describe('seletor de criação nas telas do Rebanho', () => {
  const telas = [...readdirSync(PASTA), 'PurchaseManagement/index.tsx'].filter(
    (f) =>
      f.endsWith('.tsx') &&
      !f.includes('.test.') &&
      readFileSync(join(PASTA, f), 'utf8').includes('className="page-header"')
  );

  it('toda tela com cabeçalho tem o seletor logo abaixo dele, ou um motivo para não ter', () => {
    expect(telas.length).toBeGreaterThan(8);
    const faltando = telas.filter(
      (f) =>
        !SEM_SELETOR[f] &&
        !/<\/header>\s*<SeletorDeCriacao \/>/.test(readFileSync(join(PASTA, f), 'utf8'))
    );
    expect(faltando).toEqual([]);
  });

  it('nenhum cadastro do Rebanho grava gado fixo, a não ser o pasto', () => {
    const fixos = telas.filter((f) =>
      readFileSync(join(PASTA, f), 'utf8').includes('ESPECIE_DO_CADASTRO')
    );
    expect(fixos).toEqual(['PastureManagement.tsx']);
  });
});
