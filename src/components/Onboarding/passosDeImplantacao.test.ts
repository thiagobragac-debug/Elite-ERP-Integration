import { describe, it, expect } from 'vitest';
import {
  fazendaFoiConfigurada,
  montarPassos,
  type ContagensDeImplantacao,
} from './passosDeImplantacao';

const vazio: ContagensDeImplantacao = {
  fazendaConfigurada: false,
  pastos: 0,
  lotes: 0,
  animais: 0,
  contas: 0,
  depositos: 0,
  movimentosEstoque: 0,
  usuarios: 1,
};

describe('passosDeImplantacao', () => {
  it('conta nova: oito passos, nenhum feito, ordem do primeiro dia', () => {
    const p = montarPassos(vazio);
    expect(p.map((x) => x.id)).toEqual([
      'fazenda',
      'pastos',
      'lotes',
      'animais',
      'contas',
      'depositos',
      'estoque',
      'equipe',
    ]);
    expect(p.every((x) => !x.feito)).toBe(true);
  });
  it('marca sozinho o que já tem dado', () => {
    const p = montarPassos({ ...vazio, pastos: 2, animais: 10, usuarios: 3 });
    expect(p.filter((x) => x.feito).map((x) => x.id)).toEqual(['pastos', 'animais', 'equipe']);
  });
  it('fazenda só conta como feita com nome trocado e área', () => {
    expect(fazendaFoiConfigurada([{ nome: 'Fazenda Principal', area_total: 0 }])).toBe(false);
    expect(fazendaFoiConfigurada([{ nome: 'Fazenda Principal', area_total: 500 }])).toBe(false);
    expect(fazendaFoiConfigurada([{ nome: 'Santa Rita', area_total: 0 }])).toBe(false);
    expect(fazendaFoiConfigurada([{ nome: 'Santa Rita', area_total: 820 }])).toBe(true);
  });
  it('o passo de animais abre a importação', () => {
    expect(montarPassos(vazio).find((x) => x.id === 'animais')?.href).toContain('importar=1');
  });
});
