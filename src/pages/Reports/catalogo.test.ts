import { describe, expect, it } from 'vitest';
import { handlers } from '../../hooks/report-handlers';
import { CATALOGO_RELATORIOS, TAGS_RELATORIOS, relatoriosDisponiveis } from './catalogo';

const tudo = () => true;
const PLANO_PECUARIA = ['Dashboard', 'Pecuária', 'Pecuária:Animais', 'Estoque'];

describe('catálogo de relatórios (REL-01)', () => {
  it('todo cartão tem handler e nenhum handler serve a dois cartões', () => {
    const usados = CATALOGO_RELATORIOS.map((r) => handlers[r.id]);
    expect(usados.every(Boolean)).toBe(true);
    expect(new Set(usados).size).toBe(CATALOGO_RELATORIOS.length);
  });
  it('ids retirados não abrem relatório de outro assunto', () => {
    for (const id of [7, 8, 9, 15, 17, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28]) {
      expect(handlers[String(id)]).toBeUndefined();
    }
  });
  it('não promete relatório que não existe nem selo de integridade', () => {
    const texto = JSON.stringify(CATALOGO_RELATORIOS.map(({ icon: _icon, ...r }) => r));
    expect(texto).not.toMatch(
      /Balanço Patrimonial|Carbono|ESG|NDVI|Monte Carlo|integrity|complexity/
    );
    expect(TAGS_RELATORIOS).not.toContain('Fiscal');
  });
  it('plano com "Pecuária" vê os relatórios do rebanho, e "Bovinocultura" também', () => {
    const ids = (plano: string[] | null) => relatoriosDisponiveis(tudo, plano).map((r) => r.id);
    expect(ids(PLANO_PECUARIA)).toEqual([
      '1',
      '2',
      '3',
      '4',
      '5',
      'inventario-categoria',
      'movimentacao-rebanho',
      'ganho-por-lote',
      'fechamento-confinamento',
      'evolucao-desfrute',
      'desmama',
      'carencia-vigente',
      '13',
      '14',
    ]);
    expect(ids(['Bovinocultura'])).toEqual([
      '1',
      '2',
      '3',
      '4',
      '5',
      'inventario-categoria',
      'movimentacao-rebanho',
      'ganho-por-lote',
      'fechamento-confinamento',
      'evolucao-desfrute',
      'desmama',
      'carencia-vigente',
    ]);
    expect(ids(null)).toHaveLength(
      CATALOGO_RELATORIOS.filter((r) => r.category !== 'haras').length
    );
  });
  it('relatórios do Haras só para quem contratou, cada um com a permissão da tela', () => {
    const doHaras = (can: (m: string) => boolean, contratou: boolean) =>
      relatoriosDisponiveis(can, ['Haras'], contratou)
        .filter((r) => r.category === 'haras')
        .map((r) => r.id);
    expect(doHaras(tudo, false)).toEqual([]);
    expect(doHaras(tudo, true)).toEqual(['haras-estacao', 'haras-plantel', 'haras-pendencias']);
    expect(doHaras((m) => m !== 'haras', true)).toEqual([]);
    expect(doHaras((m) => m !== 'bovinocultura_animais', true)).toEqual(['haras-estacao']);
  });
  it('perfil só vê as categorias que pode ler', () => {
    const soFrota = relatoriosDisponiveis((m) => m === 'frota', null);
    expect(new Set(soFrota.map((r) => r.category))).toEqual(new Set(['fleet']));
  });
});
